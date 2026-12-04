import 'dart:typed_data';

import 'package:get/get.dart';

import '../../core/constants/api_constants.dart';
import '../services/backend_service.dart';

/// 语音数据仓库：录音识别（STT）与文本合成（TTS）
class VoiceRepository extends GetxService {
  VoiceRepository({required BackendService backendService})
      : _backend = backendService;

  final BackendService _backend;

  /// 录音字节 → 文字（空结果返回空串）
  Future<String> transcribe(Uint8List wavBytes) async {
    final data = await _backend.postMultipart(
      ApiConstants.voiceStt,
      wavBytes,
      field: 'file',
      filename: 'recording.wav',
      timeout: ApiConstants.sttTimeout,
    );
    return data['text']?.toString() ?? '';
  }

  /// 文本 → WAV 音频字节
  Future<Uint8List> synthesize(String text) async {
    return _backend.postForBytes(
      ApiConstants.voiceTts,
      body: {'text': text},
      timeout: ApiConstants.ttsTimeout,
    );
  }
}
