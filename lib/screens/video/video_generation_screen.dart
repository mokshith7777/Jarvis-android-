import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/video_generation_service.dart';

class VideoGenerationScreen extends StatefulWidget {
  const VideoGenerationScreen({super.key});

  @override
  State<VideoGenerationScreen> createState() => _VideoGenerationScreenState();
}

class _VideoGenerationScreenState extends State<VideoGenerationScreen> {
  final _service = VideoGenerationService.instance;
  final _prompt = TextEditingController();
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  final _token = TextEditingController();
  Timer? _poller;
  VideoPlayerController? _preview;
  String _resolution = '576x1024';
  int _duration = 4;
  int _fps = 8;
  String _status = 'Not configured';
  String _jobId = '';
  String _error = '';
  double _progress = 0;
  bool _busy = false;
  bool _gpuReady = false;
  File? _videoFile;
  List<String> _historyPaths = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _service.init();
    final prefs = await SharedPreferences.getInstance();
    final history = prefs.getStringList('jarvis_video_history') ?? <String>[];
    if (!mounted) return;
    _historyPaths = history.where((path) => File(path).existsSync()).take(10).toList();
    _endpoint.text = _service.endpoint;
    _model.text = _service.model;
    setState(() => _status = _service.configured ? 'Worker configured · not yet checked' : 'Configure a free GPU worker');
  }

  @override
  void dispose() {
    _poller?.cancel();
    _preview?.dispose();
    _prompt.dispose();
    _endpoint.dispose();
    _model.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _configure() async {
    try {
      await _service.configure(endpoint: _endpoint.text, model: _model.text, token: _token.text);
      _token.clear();
      final health = await _service.health();
      if (!mounted) return;
      final gpuReady = health['cuda_available'] == true;
      setState(() {
        _gpuReady = gpuReady;
        _status = gpuReady
            ? 'Connected · CUDA GPU ready'
            : 'Worker reachable · no CUDA GPU allocated';
      });
      _message(gpuReady ? 'GPU worker ready.' : 'Worker is online, but no GPU is allocated.');
    } catch (e) {
      if (mounted) setState(() { _status = 'Connection failed'; _error = e.toString(); });
    }
  }

  Future<void> _generate() async {
    if (_busy) return;
    setState(() { _busy = true; _error = ''; _progress = 0; _status = 'Submitting job…'; _videoFile = null; });
    try {
      final result = await _service.submit(prompt: _prompt.text, resolution: _resolution, durationSeconds: _duration, fps: _fps);
      final id = (result['id'] ?? result['job_id'] ?? '').toString();
      if (id.isEmpty) throw StateError('Worker did not return a generation job ID.');
      _jobId = id;
      final state = (result['status'] ?? 'queued').toString();
      final initialProgress = result['progress'];
      setState(() { _status = state; _progress = initialProgress is num ? initialProgress.toDouble().clamp(0, 100) / 100 : 0; });
      _poller?.cancel();
      _poller = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
      await _poll();
    } catch (e) {
      if (mounted) setState(() { _busy = false; _status = 'Generation failed'; _error = e.toString(); });
    }
  }

  Future<void> _poll() async {
    if (!_busy || _jobId.isEmpty) return;
    try {
      final data = await _service.status(_jobId);
      final status = (data['status'] ?? 'processing').toString().toLowerCase();
      final rawProgress = data['progress'];
      final progress = rawProgress is num ? rawProgress.toDouble() : 0.0;
      if (status == 'failed' || status == 'error') {
        _poller?.cancel();
        if (mounted) setState(() { _busy = false; _status = 'Generation failed'; _error = (data['error'] ?? data['detail'] ?? 'Worker reported failure').toString(); });
        return;
      }
      if (status == 'cancelled' || status == 'canceled') {
        _poller?.cancel();
        if (mounted) setState(() { _busy = false; _status = 'Cancelled'; });
        return;
      }
      final url = (data['video_url'] ?? data['output_url'] ?? '').toString();
      if (status == 'completed' || status == 'succeeded' || status == 'done') {
        if (url.isEmpty) throw StateError('Worker marked the job complete but returned no MP4 URL.');
        _poller?.cancel();
        if (mounted) setState(() { _status = 'Downloading MP4…'; _progress = 1; });
        final file = await _service.download(url);
        final controller = VideoPlayerController.file(file);
        await controller.initialize();
        if (!mounted) { await controller.dispose(); return; }
        await _preview?.dispose();
        _historyPaths.remove(file.path);
        _historyPaths.insert(0, file.path);
        if (_historyPaths.length > 10) _historyPaths = _historyPaths.take(10).toList();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('jarvis_video_history', _historyPaths);
        setState(() { _videoFile = file; _preview = controller; _busy = false; _status = 'Video ready'; });
        return;
      }
      if (mounted) setState(() { _status = status; _progress = (progress / (progress > 1 ? 100 : 1)).clamp(0, 1); });
    } catch (e) {
      _poller?.cancel();
      if (mounted) setState(() { _busy = false; _status = 'Worker communication failed'; _error = e.toString(); });
    }
  }

  Future<void> _cancel() async {
    _poller?.cancel();
    try {
      if (_jobId.isNotEmpty) await _service.cancel(_jobId);
      if (mounted) setState(() { _busy = false; _status = 'Cancelled'; });
    } catch (e) {
      if (mounted) setState(() { _error = 'Cancel request failed: $e'; });
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _share() async {
    final file = _videoFile;
    if (file == null) return;
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Generated with JARVIS PRO'));
  }

  @override
  Widget build(BuildContext context) {
    const cyan = Color(0xFF00E5FF);
    return Scaffold(
      backgroundColor: const Color(0xFF050B18),
      appBar: AppBar(
        title: const Text('AI VIDEO GENERATION', style: TextStyle(letterSpacing: 1.1, fontWeight: FontWeight.w800)),
        backgroundColor: const Color(0xFF091426),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _section('GPU WORKER CONFIGURATION', Icons.cloud_outlined),
          _field(_endpoint, 'Worker HTTPS endpoint', hint: 'https://your-free-gpu-worker.example'),
          const SizedBox(height: 8),
          _field(_model, 'Video model ID', hint: 'stabilityai/stable-video-diffusion-img2vid'),
          const SizedBox(height: 8),
          _field(_token, 'Worker access token (optional)', obscure: true),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: _busy ? null : _configure, icon: const Icon(Icons.link), label: const Text('CONNECT & CHECK WORKER')),
          const SizedBox(height: 8),
          Text(_status, style: const TextStyle(color: cyan, fontWeight: FontWeight.w600)),
          const SizedBox(height: 20),
          _section('TEXT TO VIDEO', Icons.movie_creation_outlined),
          TextField(
            controller: _prompt,
            minLines: 3,
            maxLines: 6,
            style: const TextStyle(color: Colors.white),
            decoration: _decoration('Describe the video you want…'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _resolution,
            dropdownColor: const Color(0xFF12243A),
            style: const TextStyle(color: Colors.white),
            decoration: _decoration('Resolution'),
            items: const [
              DropdownMenuItem(value: '576x1024', child: Text('576 × 1024 · Portrait')),
              DropdownMenuItem(value: '1024x576', child: Text('1024 × 576 · Landscape')),
              DropdownMenuItem(value: '512x512', child: Text('512 × 512 · Square')),
            ],
            onChanged: _busy ? null : (v) => setState(() => _resolution = v ?? _resolution),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _numberControl('Duration', _duration, 2, 8, (v) => setState(() => _duration = v), 'sec')),
            const SizedBox(width: 10),
            Expanded(child: _numberControl('Frame rate', _fps, 6, 24, (v) => setState(() => _fps = v), 'fps')),
          ]),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _busy || !_service.configured || !_gpuReady ? null : _generate,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('GENERATE VIDEO'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF007C91), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 15)),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress == 0 ? null : _progress, color: cyan, backgroundColor: Colors.white12),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _cancel, icon: const Icon(Icons.cancel_outlined), label: const Text('CANCEL GENERATION')),
          ],
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.red.withValues(alpha: .12), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.redAccent.withValues(alpha: .4))), child: Text(_error, style: const TextStyle(color: Colors.redAccent))),
          ],
          if (_videoFile != null && _preview != null) ...[
            const SizedBox(height: 22),
            _section('GENERATED MP4', Icons.play_circle_outline),
            AspectRatio(aspectRatio: _preview!.value.aspectRatio, child: Stack(alignment: Alignment.center, children: [
              VideoPlayer(_preview!),
              IconButton.filled(onPressed: () => setState(() => _preview!.value.isPlaying ? _preview!.pause() : _preview!.play()), icon: Icon(_preview!.value.isPlaying ? Icons.pause : Icons.play_arrow, size: 34)),
            ])),
            const SizedBox(height: 10),
            Text(_videoFile!.path.split('/').last, style: const TextStyle(color: Colors.white70)),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _share, icon: const Icon(Icons.share), label: const Text('SHARE MP4'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: () => _message('Saved in JARVIS app storage: ${_videoFile!.path}'), icon: const Icon(Icons.save_alt), label: const Text('SAVED LOCALLY'))),
            ]),
          ],
          if (_historyPaths.isNotEmpty) ...[
            const SizedBox(height: 22),
            _section('RECENT GENERATIONS', Icons.history),
            ..._historyPaths.map((path) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.movie_outlined, color: Color(0xFF00E5FF)),
              title: Text(path.split('/').last, style: const TextStyle(color: Colors.white70), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(icon: const Icon(Icons.share, color: Colors.white70), onPressed: () => SharePlus.instance.share(ShareParams(files: [XFile(path)]))),
            )),
          ],
          const SizedBox(height: 24),
          const Text('Execution note: JARVIS sends jobs to a separately configured video worker. Stable Video Diffusion, AnimateDiff and compatible Diffusers pipelines must be installed on that GPU runtime. A chatbot model is never used as a video generator. Kaggle/Colab free GPU availability is not guaranteed; no paid fallback is enabled.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.45)),
        ],
      ),
    );
  }

  Widget _section(String title, IconData icon) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(children: [Icon(icon, color: const Color(0xFF00E5FF)), const SizedBox(width: 9), Text(title, style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.w800, letterSpacing: .8))]),
  );

  Widget _field(TextEditingController controller, String label, {String? hint, bool obscure = false}) => TextField(
    controller: controller,
    obscureText: obscure,
    style: const TextStyle(color: Colors.white),
    decoration: _decoration(label).copyWith(hintText: hint),
  );

  InputDecoration _decoration(String label) => InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: Colors.white70),
    hintStyle: const TextStyle(color: Colors.white30),
    filled: true,
    fillColor: const Color(0xFF101E31),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white12)),
  );

  Widget _numberControl(String label, int value, int min, int max, ValueChanged<int> changed, String suffix) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: const Color(0xFF101E31), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: Colors.white70)),
      Row(children: [
        IconButton(onPressed: _busy || value <= min ? null : () => changed(value - 1), icon: const Icon(Icons.remove, color: Colors.white70)),
        Expanded(child: Text('$value $suffix', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
        IconButton(onPressed: _busy || value >= max ? null : () => changed(value + 1), icon: const Icon(Icons.add, color: Colors.white70)),
      ]),
    ]),
  );
}
