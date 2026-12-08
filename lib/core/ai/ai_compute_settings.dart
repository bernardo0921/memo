import 'dart:convert';
import 'dart:io';

enum AiDeviceType { gpu, igpu, cpu, accel, other }

class AiComputeDevice {
  const AiComputeDevice({
    required this.id,
    required this.name,
    required this.backend,
    required this.type,
    required this.memoryTotalBytes,
    required this.memoryFreeBytes,
  });

  final String id;
  final String name;
  final String backend;
  final AiDeviceType type;
  final int memoryTotalBytes;
  final int memoryFreeBytes;

  bool get isGpu => type == AiDeviceType.gpu || type == AiDeviceType.igpu;

  String get typeLabel => switch (type) {
    AiDeviceType.gpu => 'Dedicated GPU',
    AiDeviceType.igpu => 'Integrated GPU',
    AiDeviceType.cpu => 'CPU',
    AiDeviceType.accel => 'Accelerator',
    AiDeviceType.other => 'Compute device',
  };

  String get memoryLabel {
    if (memoryTotalBytes <= 0) return '';
    return '${_formatBytes(memoryFreeBytes)} free of ${_formatBytes(memoryTotalBytes)}';
  }

  factory AiComputeDevice.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] as String? ?? 'other').toLowerCase();
    final type = switch (typeName) {
      'gpu' => AiDeviceType.gpu,
      'igpu' => AiDeviceType.igpu,
      'cpu' => AiDeviceType.cpu,
      'accel' => AiDeviceType.accel,
      _ => AiDeviceType.other,
    };
    return AiComputeDevice(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Unknown device',
      backend: json['backend'] as String? ?? '',
      type: type,
      memoryTotalBytes: (json['memoryTotalBytes'] as num?)?.toInt() ?? 0,
      memoryFreeBytes: (json['memoryFreeBytes'] as num?)?.toInt() ?? 0,
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(1)} GB';
    }
    return '${(bytes / mb).round()} MB';
  }
}

class AiComputeSettings {
  const AiComputeSettings({
    this.deviceId = autoDeviceId,
    this.gpuLayers = autoGpuLayers,
  });

  static const autoDeviceId = 'auto';
  static const cpuDeviceId = 'cpu';
  static const autoGpuLayers = -1;
  static const allGpuLayers = -2;

  final String deviceId;
  final int gpuLayers;

  bool get isCpuSelected => deviceId == cpuDeviceId || gpuLayers == 0;

  AiComputeSettings copyWith({String? deviceId, int? gpuLayers}) =>
      AiComputeSettings(
        deviceId: deviceId ?? this.deviceId,
        gpuLayers: gpuLayers ?? this.gpuLayers,
      );

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'gpuLayers': gpuLayers,
  };

  factory AiComputeSettings.fromJson(Map<String, dynamic> json) {
    final deviceId = json['deviceId'];
    final gpuLayers = json['gpuLayers'];
    return AiComputeSettings(
      deviceId: deviceId is String && deviceId.trim().isNotEmpty
          ? deviceId.trim()
          : autoDeviceId,
      gpuLayers: gpuLayers is num ? gpuLayers.toInt() : autoGpuLayers,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AiComputeSettings &&
      other.deviceId == deviceId &&
      other.gpuLayers == gpuLayers;

  @override
  int get hashCode => Object.hash(deviceId, gpuLayers);
}

class AiEngineStatus {
  const AiEngineStatus({
    this.isLoaded = false,
    this.activeDeviceName = '',
    this.offloadedLayers = 0,
    this.totalLayers = 0,
  });

  final bool isLoaded;
  final String activeDeviceName;
  final int offloadedLayers;
  final int totalLayers;
}

class AiSettingsStore {
  AiSettingsStore({this._storageDirectory});

  final Directory? _storageDirectory;

  Future<File> settingsFile() async {
    final storageDirectory = _storageDirectory;
    if (storageDirectory != null) {
      await storageDirectory.create(recursive: true);
      return File(
        '${storageDirectory.path}${Platform.pathSeparator}settings.json',
      );
    }

    final String? basePath;
    if (Platform.isWindows) {
      basePath =
          Platform.environment['APPDATA'] ??
          Platform.environment['USERPROFILE'];
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      basePath = home == null
          ? null
          : '$home${Platform.pathSeparator}Library'
                '${Platform.pathSeparator}Application Support';
    } else {
      final home = Platform.environment['HOME'];
      basePath =
          Platform.environment['XDG_DATA_HOME'] ??
          (home == null
              ? null
              : '$home${Platform.pathSeparator}.local${Platform.pathSeparator}share');
    }
    if (basePath == null || basePath.isEmpty) {
      throw const FileSystemException(
        'Could not locate the user settings directory for Memo.',
      );
    }
    final directory = Directory('$basePath${Platform.pathSeparator}Memo');
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}settings.json');
  }

  Future<AiComputeSettings> load() async {
    try {
      final file = await settingsFile();
      if (!await file.exists()) return const AiComputeSettings();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return const AiComputeSettings();
      return AiComputeSettings.fromJson(decoded);
    } catch (_) {
      return const AiComputeSettings();
    }
  }

  Future<void> save(AiComputeSettings settings) async {
    final file = await settingsFile();
    final temporaryFile = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporaryFile.writeAsString(
        jsonEncode(settings.toJson()),
        flush: true,
      );
      await temporaryFile.rename(file.path);
    } finally {
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
    }
  }
}
