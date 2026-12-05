package com.mokshith.jarvis.ai

import android.Manifest
import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.*
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.ImageReader
import android.os.*
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.atomic.AtomicBoolean

/** User-armed foreground watchdog. Camera and location only; no audio APIs. */
class SentryForegroundService : Service(), SensorEventListener {
 companion object {
  const val ACTION_START="com.mokshith.jarvis.SENTRY_START"
  const val ACTION_STOP="com.mokshith.jarvis.SENTRY_STOP"
  private const val CHANNEL="jarvis_sentry"
  @Volatile var isRunning=false; private set
  @Volatile var eventDispatcher: ((Map<String,Any?>)->Unit)?=null
 }
 private var sensors:SensorManager?=null
 private var locations:LocationManager?=null
 private var cameras:CameraManager?=null
 private var motion:Sensor?=null
 private var camera:CameraDevice?=null
 private var session:CameraCaptureSession?=null
 private var reader:ImageReader?=null
 private var latest:Location?=null
 private var lastTrigger=0L
 private var candidate=0L
 private var samples=0
 private var gravity=FloatArray(3)
 private var gravityReady=false
 private var thread:HandlerThread?=null
 private var worker:Handler?=null
 private val busy=AtomicBoolean(false)

 override fun onCreate() {
  super.onCreate()
  getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL,"SENTRY watchdog",NotificationManager.IMPORTANCE_LOW))
  sensors=getSystemService(Context.SENSOR_SERVICE) as SensorManager
  locations=getSystemService(Context.LOCATION_SERVICE) as LocationManager
  cameras=getSystemService(Context.CAMERA_SERVICE) as CameraManager
  thread=HandlerThread("SentryCamera").also{it.start()}; worker=Handler(thread!!.looper)
 }
 override fun onStartCommand(intent:Intent?,flags:Int,id:Int):Int {
  if(intent?.action==ACTION_STOP){stopWatch();stopSelf();return START_NOT_STICKY}
  if(intent?.action!=ACTION_START)return START_NOT_STICKY
  if(!allowed(Manifest.permission.CAMERA)||!(allowed(Manifest.permission.ACCESS_FINE_LOCATION)||allowed(Manifest.permission.ACCESS_COARSE_LOCATION))){stopSelf();return START_NOT_STICKY}
  startForeground(7301,buildNotification());startWatch();return START_NOT_STICKY
 }
 private fun allowed(p:String)=ContextCompat.checkSelfPermission(this,p)==PackageManager.PERMISSION_GRANTED
 private fun buildNotification():Notification {
  val flags=PendingIntent.FLAG_UPDATE_CURRENT or (if(Build.VERSION.SDK_INT>=23)PendingIntent.FLAG_IMMUTABLE else 0)
  val stop=PendingIntent.getService(this,7302,Intent(this,SentryForegroundService::class.java).setAction(ACTION_STOP),flags)
  val open=packageManager.getLaunchIntentForPackage(packageName)?.let{PendingIntent.getActivity(this,7303,it,flags)}
  return NotificationCompat.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_lock_lock)
   .setContentTitle("JARVIS SENTRY is armed").setContentText("Motion watch · camera and location active")
   .setOngoing(true).setCategory(NotificationCompat.CATEGORY_SERVICE).setPriority(NotificationCompat.PRIORITY_LOW)
   .setContentIntent(open).addAction(android.R.drawable.ic_media_pause,"Stop SENTRY",stop).build()
 }
 private fun startWatch(){
  if(isRunning)return
  val s=sensors?.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)?:sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
  if(s==null||sensors?.registerListener(this,s,SensorManager.SENSOR_DELAY_NORMAL)!=true){stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();return}
  motion=s;isRunning=true;refreshLocation()
 }
 private val locationListener=LocationListener{latest=it}
 @Suppress("MissingPermission")
 private fun refreshLocation(){
  try { locations?.getProviders(true)?.forEach{p->
   if((p==LocationManager.GPS_PROVIDER&&allowed(Manifest.permission.ACCESS_FINE_LOCATION))||
    (p==LocationManager.NETWORK_PROVIDER&&(allowed(Manifest.permission.ACCESS_FINE_LOCATION)||allowed(Manifest.permission.ACCESS_COARSE_LOCATION)))){
    locations?.getLastKnownLocation(p)?.let{latest=it}
    locations?.requestLocationUpdates(p,5000L,5f,locationListener,Looper.getMainLooper())
   }
  }}catch(e:Exception){android.util.Log.w("SENTRY","Location unavailable",e)}
 }
 override fun onSensorChanged(e:SensorEvent?){
  if(!isRunning||e==null||e.values.size<3)return
  val v=FloatArray(3)
  if(e.sensor.type==Sensor.TYPE_ACCELEROMETER){for(i in 0..2){gravity[i]=if(!gravityReady)e.values[i] else .8f*gravity[i]+.2f*e.values[i];v[i]=e.values[i]-gravity[i]};gravityReady=true}
  else for(i in 0..2)v[i]=e.values[i]
  val mag=kotlin.math.sqrt((v[0]*v[0]+v[1]*v[1]+v[2]*v[2]).toDouble()).toFloat()
  val now=System.currentTimeMillis()
  if(mag>=3.5f){samples=if(samples==0||now-candidate<=700L)samples+1 else 1;candidate=now
   if(samples>=2&&now-lastTrigger>=15000L){samples=0;lastTrigger=now;captureEvidence(mag)}
  }else{samples=0;candidate=0}
 }
 private fun captureEvidence(delta:Float){
  if(!busy.compareAndSet(false,true))return
  val loc=latest
  val extra=mutableMapOf<String,Any?>()
  if(loc!=null){extra["latitude"]=loc.latitude;extra["longitude"]=loc.longitude;extra["accuracy"]=loc.accuracy.toDouble()}
  capturePhoto{bytes->
   val data=mutableMapOf<String,Any?>("type" to "sentry_breach","timestamp" to System.currentTimeMillis(),"delta" to delta.toDouble(),"base64" to if(bytes.isNotEmpty())Base64.encodeToString(bytes,Base64.NO_WRAP) else "")
   data.putAll(extra);Handler(Looper.getMainLooper()).post{eventDispatcher?.invoke(data)};busy.set(false)
  }
 }
 @Suppress("MissingPermission")
 private fun capturePhoto(done:(ByteArray)->Unit){
  if(!allowed(Manifest.permission.CAMERA)){done(ByteArray(0));return}
  val h=worker?:run{done(ByteArray(0));return}
  try{
   // SENTRY evidence must use the user-requested front-facing camera only.
   // Never fall back to the rear camera if no front camera is available.
   val id=cameras?.cameraIdList?.firstOrNull{
    cameras?.getCameraCharacteristics(it)?.get(CameraCharacteristics.LENS_FACING)==CameraCharacteristics.LENS_FACING_FRONT
   }
   if(id==null){android.util.Log.w("SENTRY","Front camera unavailable");done(ByteArray(0));return}
   cameras?.openCamera(id,object:CameraDevice.StateCallback(){
    override fun onOpened(d:CameraDevice){
     camera=d;val r=ImageReader.newInstance(1280,720,ImageFormat.JPEG,2);reader=r
     r.setOnImageAvailableListener({ src ->
      val img=src.acquireLatestImage()
      if(img!=null){val b=img.planes[0].buffer;val bytes=ByteArray(b.remaining());b.get(bytes);img.close();closeCamera();done(bytes)}
     },h)
     try{d.createCaptureSession(listOf(r.surface),object:CameraCaptureSession.StateCallback(){
      override fun onConfigured(s:CameraCaptureSession){session=s;try{val req=d.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply{addTarget(r.surface);set(CaptureRequest.JPEG_QUALITY,85.toByte())}.build();s.capture(req,null,h)}catch(x:Exception){closeCamera();done(ByteArray(0))}}
      override fun onConfigureFailed(s:CameraCaptureSession){closeCamera();done(ByteArray(0))}
     },h)}catch(x:Exception){closeCamera();done(ByteArray(0))}
    }
    override fun onDisconnected(d:CameraDevice){closeCamera();done(ByteArray(0))}
    override fun onError(d:CameraDevice,error:Int){closeCamera();done(ByteArray(0))}
   },h)
  }catch(x:Exception){android.util.Log.e("SENTRY","Camera capture failed",x);closeCamera();done(ByteArray(0))}
 }
 private fun closeCamera(){try{session?.close()}catch(_:Exception){};try{camera?.close()}catch(_:Exception){};try{reader?.close()}catch(_:Exception){};session=null;camera=null;reader=null}
 private fun stopWatch(){isRunning=false;try{sensors?.unregisterListener(this)}catch(_:Exception){};try{locations?.removeUpdates(locationListener)}catch(_:Exception){};closeCamera();stopForeground(STOP_FOREGROUND_REMOVE)}
 override fun onAccuracyChanged(sensor:Sensor?,accuracy:Int){}
 override fun onDestroy(){stopWatch();thread?.quitSafely();thread=null;worker=null;super.onDestroy()}
 override fun onBind(intent:Intent?):IBinder?=null
}