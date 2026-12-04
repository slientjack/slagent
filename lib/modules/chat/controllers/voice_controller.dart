import 'dart:io';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';

import '../../../data/repositories/voice_repository.dart';
import '../controllers/chat_controller.dart';

/// 语音控制器：录音（STT 输入）、朗读（TTS 输出）、自动朗读开关
///
/// 交互流程（点击开始/结束）：
/// - 点麦克风开始录音（16k/mono WAV）→ 再点结束 → 上传识别 → 文本直接发送
///   （复用 ChatController.send 全链路：权限卡/停止/历史一致）
/// - AI 回复到达且自动朗读开启 → TTS 合成 WAV → 本地播放，可随时停止
class VoiceController extends GetxController {
  VoiceController({required VoiceRepository repository})
      : _repository = repository;

  final VoiceRepository _repository;

  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  /// 正在录音（点击结束）
  final isRecording = false.obs;

  /// 录音结束后正在识别（按钮显示转圈）
  final isTranscribing = false.obs;

  /// 正在朗读 AI 回复
  final isSpeaking = false.obs;

  /// 自动朗读开关（默认关闭，由顶栏图标切换）
  final autoSpeak = false.obs;

  /// 录音临时文件路径
  String? _recordingPath;

  @override
  void onInit() {
    super.onInit();
    // 播放完成（自然播完或 stop）后复位朗读状态
    _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        isSpeaking.value = false;
      }
    });
  }

  // ------------------------------------------------------------------
  // 录音 → 识别 → 发送
  // ------------------------------------------------------------------

  /// 点击麦克风：开始录音
  Future<void> startRecording() async {
    if (isRecording.value || isTranscribing.value) return;
    try {
      final has = await _recorder.hasPermission();
      if (!has) {
        Get.snackbar('无法录音', '请在系统设置中允许 slagent 访问麦克风');
        return;
      }
      final dir = Directory.systemTemp;
      _recordingPath = '${dir.path}/slagent_recording.wav';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: _recordingPath!,
      );
      isRecording.value = true;
    } catch (e) {
      Get.snackbar('无法开始录音', e.toString());
    }
  }

  /// 再次点击麦克风：结束录音 → 识别 → 直接作为消息发送
  Future<void> stopAndSend() async {
    if (!isRecording.value) return;
    final path = await _recorder.stop();
    isRecording.value = false;
    if (path == null) return;

    isTranscribing.value = true;
    try {
      final bytes = await File(path).readAsBytes();
      final text = await _repository.transcribe(bytes);
      if (text.trim().isEmpty) {
        Get.snackbar('未识别到语音', '请重试，或直接用键盘输入');
        return;
      }
      // 与键盘输入走完全同一条链路
      await Get.find<ChatController>().send(text);
    } catch (e) {
      Get.snackbar('语音识别失败', e.toString());
    } finally {
      isTranscribing.value = false;
      // 清理临时录音（本地推理不留痕）
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------
  // 朗读（TTS）
  // ------------------------------------------------------------------

  /// 朗读一段文本（不阻塞调用方；失败静默降级为不朗读）
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    if (isSpeaking.value) await stopSpeaking();
    try {
      final wav = await _repository.synthesize(text);
      await _player.setAudioSource(_WavBytesSource(wav));
      isSpeaking.value = true;
      _player.play();
    } catch (e) {
      isSpeaking.value = false;
      Get.snackbar('朗读失败', e.toString());
    }
  }

  /// 停止朗读
  Future<void> stopSpeaking() async {
    try {
      await _player.stop();
    } finally {
      isSpeaking.value = false;
    }
  }

  @override
  void onClose() {
    _recorder.dispose();
    _player.dispose();
    super.onClose();
  }
}

/// 内存 WAV bytes 音频源（just_audio 0.9.46 无内置 BytesSource，自定义实现）
class _WavBytesSource extends StreamAudioSource {
  _WavBytesSource(this.bytes);

  final Uint8List bytes;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    start ??= 0;
    end ??= bytes.length;
    return StreamAudioResponse(
      sourceLength: bytes.length,
      contentLength: end - start,
      offset: start,
      stream: Stream.value(bytes.sublist(start, end)),
      contentType: 'audio/wav',
    );
  }
}
