import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo/core/ai/ai_compute_settings.dart';

void main() {
  late Directory storageDirectory;
  late AiSettingsStore store;

  setUp(() async {
    storageDirectory = await Directory.systemTemp.createTemp('memo-settings-');
    store = AiSettingsStore(storageDirectory: storageDirectory);
  });

  tearDown(() async {
    if (await storageDirectory.exists()) {
      await storageDirectory.delete(recursive: true);
    }
  });

  test('returns default auto settings when settings file is absent', () async {
    final settings = await store.load();
    expect(settings.deviceId, AiComputeSettings.autoDeviceId);
    expect(settings.gpuLayers, AiComputeSettings.autoGpuLayers);
  });

  test('saves and reloads selected GPU device and layer setting', () async {
    const updated = AiComputeSettings(deviceId: 'Vulkan0', gpuLayers: 24);
    await store.save(updated);

    final loaded = await store.load();
    expect(loaded, updated);
  });

  test('parses compute device JSON from native bridge', () {
    final device = AiComputeDevice.fromJson({
      'id': 'Vulkan0',
      'name': 'NVIDIA GeForce MX450',
      'backend': 'Vulkan',
      'type': 'gpu',
      'memoryTotalBytes': 2147483648,
      'memoryFreeBytes': 1932735283,
    });

    expect(device.id, 'Vulkan0');
    expect(device.name, 'NVIDIA GeForce MX450');
    expect(device.isGpu, isTrue);
    expect(device.typeLabel, 'Dedicated GPU');
    expect(device.memoryLabel, '1.8 GB free of 2.0 GB');
  });
}
