// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:ink_notes/core/platform/android_intent_service.dart';
import 'package:path/path.dart' as p;

/// Valid 1x1 RGBA PNG fixture (67 bytes) for deterministic image intent E2E.
const List<int> kE2eTinyPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

/// Test-only [FilePickerPlatform] that intercepts native file/save dialogs and
/// writes real bytes to [saveOutputDir] without touching production widgets.
final class FakeFilePickerPlatform extends FilePickerPlatform {
  FakeFilePickerPlatform({required this.saveOutputDir});

  final Directory saveOutputDir;
  File? nextPickedFile;
  Directory? nextPickedDirectory;
  final List<File> savedFiles = <File>[];

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final file = nextPickedFile;
    if (file == null) return null;
    return _FakePlatformFile(file);
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => nextPickedDirectory?.path;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    void Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (!await saveOutputDir.exists()) {
      await saveOutputDir.create(recursive: true);
    }
    final safeName = p.basename(fileName);
    final outFile = File(p.join(saveOutputDir.path, safeName));
    await outFile.writeAsBytes(bytes, flush: true);
    savedFiles.add(outFile);
    return Uri.file(outFile.path);
  }
}

final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

  @override
  Uri get uri => _file.uri;

  @override
  Never get xFile => throw UnimplementedError('xFile is unused in E2E tests.');

  @override
  int? lengthSync() => _file.lengthSync();

  @override
  Future<int?> length() => _file.length();

  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      _file.openRead().map(Uint8List.fromList);
}

/// Deterministic [BinaryMessenger] driving [AndroidIntentService] over the real
/// `StandardMethodCodec` for cold-launch (`getInitialIntent`) and warm-launch
/// (`onNewIntent`) E2E tests on both Android emulators and desktop hosts.
///
/// Payload schema contract (aligned with `IncomingIntentParser.kt`):
/// - `action`: short action name `"VIEW"`, `"SEND"`, or `"SEND_MULTIPLE"`
/// - `files`: `List<Map<String, String>>` where each entry carries
///   `path`, `mimeType`, and `displayName`
/// - optional `errorCode`, `maxSizeMb`, and `oversizedFiles` when a size limit
///   is exceeded
final class FakeAndroidIntentBinaryMessenger extends BinaryMessenger {
  FakeAndroidIntentBinaryMessenger({this.initialIntentPayload}) {
    if (initialIntentPayload != null) {
      assertValidKotlinBridgePayload(initialIntentPayload!);
    }
  }

  static const StandardMethodCodec _codec = StandardMethodCodec();
  static const Set<String> validBridgeActions = <String>{
    'VIEW',
    'SEND',
    'SEND_MULTIPLE',
  };

  /// Verifies that [payload] matches the exact map schema emitted by
  /// `IncomingIntentParser.kt` so E2E fakes cannot drift from the Kotlin bridge.
  static void assertValidKotlinBridgePayload(Map<String, Object?> payload) {
    final action = payload['action'];
    if (action is! String || !validBridgeActions.contains(action)) {
      throw ArgumentError.value(
        action,
        'payload.action',
        'Expected short Kotlin bridge action in $validBridgeActions',
      );
    }
    final files = payload['files'];
    if (files is! List) {
      throw ArgumentError.value(
        files,
        'payload.files',
        'Expected a List of file maps matching IncomingIntentParser.kt',
      );
    }
    for (final entry in files) {
      if (entry is! Map ||
          entry['path'] is! String ||
          entry['mimeType'] is! String ||
          entry['displayName'] is! String) {
        throw ArgumentError.value(
          entry,
          'payload.files[]',
          'Each file entry must contain string path, mimeType, and displayName',
        );
      }
    }
  }

  Map<String, Object?>? initialIntentPayload;
  MessageHandler? _handler;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) async {
    if (channel != kAndroidIntentsChannelName || message == null) {
      return null;
    }
    final call = _codec.decodeMethodCall(message);
    if (call.method == 'getInitialIntent') {
      final payload = initialIntentPayload;
      initialIntentPayload = null;
      return _codec.encodeSuccessEnvelope(payload);
    }
    return _codec.encodeSuccessEnvelope(null);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (channel == kAndroidIntentsChannelName) {
      _handler = handler;
    }
  }

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) async {
    if (channel == kAndroidIntentsChannelName && _handler != null) {
      final response = await _handler!(data);
      callback?.call(response);
      return;
    }
    callback?.call(null);
  }

  /// Delivers a warm-launch `onNewIntent` payload into [AndroidIntentService].
  Future<void> emitWarmIntent(Map<String, Object?> payload) async {
    assertValidKotlinBridgePayload(payload);
    final handler = _handler;
    if (handler == null) {
      throw StateError(
        'AndroidIntentService has not registered an onNewIntent handler yet.',
      );
    }
    final encoded = _codec.encodeMethodCall(MethodCall('onNewIntent', payload));
    await handler(encoded);
  }
}
