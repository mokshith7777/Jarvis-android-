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
 private var warmupReader:ImageReader?=null
 private var jpegReader:ImageReader?=null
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
  val finished=AtomicBoolean(false)
  fun finish(bytes:ByteArray){
   if(finished.compareAndSet(false,true)){
    closeCamera()
    done(bytes)
   }
  }
  try{
   // SENTRY remains front-camera-only and runs only while the foreground
   // service is explicitly armed by the device owner.
   val manager=cameras?:run{finish(ByteArray(0));return}
   val id=manager.cameraIdList.firstOrNull{cameraId->
    manager.getCameraCharacteristics(cameraId).get(CameraCharacteristics.LENS_FACING)==CameraCharacteristics.LENS_FACING_FRONT
   }?:run{android.util.Log.w("SENTRY","Front camera unavailable");finish(ByteArray(0));return}
   val characteristics=manager.getCameraCharacteristics(id)
   val map=characteristics.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
    ?:run{finish(ByteArray(0));return}
   val jpegSizes=map.getOutputSizes(ImageFormat.JPEG)?.toList().orEmpty()
   val chosen=jpegSizes.filter{it.width<=1920&&it.height<=1080}
    .minByOrNull{ kotlin.math.abs(it.width-1920)+kotlin.math.abs(it.height-1080) }
    ?:jpegSizes.minByOrNull{ kotlin.math.abs(it.width-1280)+kotlin.math.abs(it.height-720) }
    ?:run{finish(ByteArray(0));return}
   val yuv=ImageReader.newInstance(640,480,ImageFormat.YUV_420_888,2)
   val jpeg=ImageReader.newInstance(chosen.width,chosen.height,ImageFormat.JPEG,2)
   warmupReader=yuv
   jpegReader=jpeg
   yuv.setOnImageAvailableListener({source->
    try{source.acquireLatestImage()?.close()}catch(error:Exception){
     android.util.Log.w("SENTRY","Warmup frame disposal failed",error)
    }
   },h)
   jpeg.setOnImageAvailableListener({source->
    try{
     val image=source.acquireLatestImage()
     if(image!=null){
      val buffer=image.planes[0].buffer
      val bytes=ByteArray(buffer.remaining())
      buffer.get(bytes)
      image.close()
      finish(bytes)
     }
    }catch(error:Exception){
     android.util.Log.e("SENTRY","JPEG read failed",error)
     finish(ByteArray(0))
    }
   },h)

   manager.openCamera(id,object:CameraDevice.StateCallback(){
    override fun onOpened(device:CameraDevice){
     if(finished.get()){device.close();return}
     camera=device
     try{
      device.createCaptureSession(listOf(yuv.surface,jpeg.surface),object:CameraCaptureSession.StateCallback(){
       override fun onConfigured(captureSession:CameraCaptureSession){
        if(finished.get()){captureSession.close();return}
        session=captureSession
        val captureStarted=AtomicBoolean(false)
        var warmupFrames=0
        fun triggerStill(){
         if(!captureStarted.compareAndSet(false,true)||finished.get())return
         try{
          captureSession.stopRepeating()
          val sensorOrientation=characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION)?:0
          val deviceRotation=when((getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager).defaultDisplay.rotation){
           android.view.Surface.ROTATION_90->90
           android.view.Surface.ROTATION_180->180
           android.view.Surface.ROTATION_270->270
           else->0
          }
          val jpegOrientation=(sensorOrientation-deviceRotation+360)%360
          val still=device.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply{
           addTarget(jpeg.surface)
           set(CaptureRequest.CONTROL_MODE,CaptureRequest.CONTROL_MODE_AUTO)
           set(CaptureRequest.CONTROL_AE_MODE,CaptureRequest.CONTROL_AE_MODE_ON)
           set(CaptureRequest.CONTROL_AWB_MODE,CaptureRequest.CONTROL_AWB_MODE_AUTO)
           set(CaptureRequest.FLASH_MODE,CaptureRequest.FLASH_MODE_OFF)
           set(CaptureRequest.CONTROL_EFFECT_MODE,CaptureRequest.CONTROL_EFFECT_MODE_OFF)
           set(CaptureRequest.JPEG_QUALITY,92.toByte())
           set(CaptureRequest.JPEG_ORIENTATION,jpegOrientation)
           if(characteristics.get(CameraCharacteristics.EDGE_AVAILABLE_EDGE_MODES)?.contains(CaptureRequest.EDGE_MODE_HIGH_QUALITY)==true)
            set(CaptureRequest.EDGE_MODE,CaptureRequest.EDGE_MODE_HIGH_QUALITY)
           if(characteristics.get(CameraCharacteristics.NOISE_REDUCTION_AVAILABLE_NOISE_REDUCTION_MODES)?.contains(CaptureRequest.NOISE_REDUCTION_MODE_HIGH_QUALITY)==true)
            set(CaptureRequest.NOISE_REDUCTION_MODE,CaptureRequest.NOISE_REDUCTION_MODE_HIGH_QUALITY)
           if(characteristics.get(CameraCharacteristics.COLOR_CORRECTION_AVAILABLE_MODES)?.contains(CaptureRequest.COLOR_CORRECTION_MODE_HIGH_QUALITY)==true)
            set(CaptureRequest.COLOR_CORRECTION_MODE,CaptureRequest.COLOR_CORRECTION_MODE_HIGH_QUALITY)
          }.build()
          captureSession.capture(still,object:CameraCaptureSession.CaptureCallback(){
           override fun onCaptureFailed(s:CameraCaptureSession,request:CaptureRequest,failure:CaptureFailure){
            android.util.Log.w("SENTRY","Still capture failed: ${failure.reason}")
            finish(ByteArray(0))
           }
          },h)
         }catch(error:Exception){
          android.util.Log.e("SENTRY","Still capture request failed",error)
          finish(ByteArray(0))
         }
        }
        try{
         val preview=device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply{
          addTarget(yuv.surface)
          set(CaptureRequest.CONTROL_MODE,CaptureRequest.CONTROL_MODE_AUTO)
          set(CaptureRequest.CONTROL_AE_MODE,CaptureRequest.CONTROL_AE_MODE_ON)
          set(CaptureRequest.CONTROL_AWB_MODE,CaptureRequest.CONTROL_AWB_MODE_AUTO)
          set(CaptureRequest.FLASH_MODE,CaptureRequest.FLASH_MODE_OFF)
          set(CaptureRequest.CONTROL_EFFECT_MODE,CaptureRequest.CONTROL_EFFECT_MODE_OFF)
          set(CaptureRequest.CONTROL_SCENE_MODE,CaptureRequest.CONTROL_SCENE_MODE_DISABLED)
          val afModes=characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
          if(afModes?.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)==true)
           set(CaptureRequest.CONTROL_AF_MODE,CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
         }.build()
         captureSession.setRepeatingRequest(preview,object:CameraCaptureSession.CaptureCallback(){
          override fun onCaptureCompleted(s:CameraCaptureSession,request:CaptureRequest,result:TotalCaptureResult){
           warmupFrames++
           val ae=result.get(CaptureResult.CONTROL_AE_STATE)
           val awb=result.get(CaptureResult.CONTROL_AWB_STATE)
           val aeReady=ae==CaptureResult.CONTROL_AE_STATE_CONVERGED||
            ae==CaptureResult.CONTROL_AE_STATE_LOCKED||
            ae==CaptureResult.CONTROL_AE_STATE_FLASH_REQUIRED
           val awbReady=awb==CaptureResult.CONTROL_AWB_STATE_CONVERGED||
            awb==CaptureResult.CONTROL_AWB_STATE_LOCKED
           if(warmupFrames>=8&&aeReady&&awbReady)triggerStill()
          }
         },h)
         h.postDelayed({triggerStill()},1000L)
        }catch(error:Exception){
         android.util.Log.e("SENTRY","3A warmup failed",error)
         finish(ByteArray(0))
        }
       }
       override fun onConfigureFailed(captureSession:CameraCaptureSession){
        android.util.Log.w("SENTRY","Camera session configuration failed")
        finish(ByteArray(0))
       }
      },h)
     }catch(error:Exception){
      android.util.Log.e("SENTRY","Camera session creation failed",error)
      finish(ByteArray(0))
     }
    }
    override fun onDisconnected(device:CameraDevice){device.close();finish(ByteArray(0))}
    override fun onError(device:CameraDevice,error:Int){device.close();finish(ByteArray(0))}
   },h)
  }catch(error:Exception){
   android.util.Log.e("SENTRY","Camera capture failed",error)
   finish(ByteArray(0))
  }
 }
 private fun closeCamera(){
  try{session?.stopRepeating()}catch(_:Exception){}
  try{session?.close()}catch(_:Exception){}
  try{camera?.close()}catch(_:Exception){}
  try{warmupReader?.close()}catch(_:Exception){}
  try{jpegReader?.close()}catch(_:Exception){}
  session=null;camera=null;warmupReader=null;jpegReader=null
 }
 private fun stopWatch(){isRunning=false;try{sensors?.unregisterListener(this)}catch(_:Exception){};try{locations?.removeUpdates(locationListener)}catch(_:Exception){};closeCamera();stopForeground(STOP_FOREGROUND_REMOVE)}
 override fun onAccuracyChanged(sensor:Sensor?,accuracy:Int){}
 override fun onDestroy(){stopWatch();thread?.quitSafely();thread=null;worker=null;super.onDestroy()}
 override fun onBind(intent:Intent?):IBinder?=null
}