import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'settings.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.notes,
    required this.downloadUrl,
    required this.sha256,
    required this.hasUpdate,
  });

  final String version;
  final int buildNumber;
  final String notes;
  final String downloadUrl;
  final String sha256;
  final bool hasUpdate;
}

/// Cross-platform In-App Auto Update service.
/// Reads `latest.json` hosted on DigitalOcean Spaces (or any HTTPS static host),
/// verifies SHA-256, and triggers native install on Android (APK) or Windows (ZIP self-update).
class UpdateService {
  UpdateService(this.settings);
  final AppSettings settings;

  static const String currentVersion = '0.2.10';
  static const int currentBuildNumber = 11;
  static const _androidChannel = MethodChannel('hik_tpp/updater');

  String get _platformKey {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    return 'linux';
  }

  static bool _isNewerVersion(
    String remoteVer,
    int remoteBuild,
    String localVer,
    int localBuild,
  ) {
    final rParts = remoteVer.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final lParts = localVer.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r != l) return r > l;
    }
    return remoteBuild > localBuild;
  }

  Future<UpdateInfo?> checkForUpdate() async {
    final rawUrl = settings.updateManifestUrl.trim();
    if (rawUrl.isEmpty) return null;

    // Support both:
    // 1) MS Dashboard API base URL (e.g. https://m2s.space/api -> /app/version?platform=...&current_version_code=...)
    // 2) Static DigitalOcean Spaces latest.json URL
    final isJsonManifest = rawUrl.toLowerCase().endsWith('.json');
    final uri = isJsonManifest
        ? Uri.parse(rawUrl)
        : Uri.parse('${rawUrl.replaceAll(RegExp(r'/+$'), '')}/app/version').replace(
            queryParameters: {
              'platform': _platformKey,
              'current_version_code': '$currentBuildNumber',
            },
          );

    final res = await http
        .get(uri, headers: {'Cache-Control': 'no-cache'})
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('Update check failed (HTTP ${res.statusCode})');
    }

    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;

    // MS Dashboard API response format: { update_available, latest_release: { version_name, version_code, download_url, release_notes, is_force_update } }
    if (body.containsKey('latest_release') || body.containsKey('update_available')) {
      final latest = body['latest_release'];
      if (latest is! Map<String, dynamic>) {
        return const UpdateInfo(
          version: currentVersion,
          buildNumber: currentBuildNumber,
          notes: '',
          downloadUrl: '',
          sha256: '',
          hasUpdate: false,
        );
      }
      final version = '${latest['version_name'] ?? currentVersion}'.trim();
      final buildNumber = int.tryParse('${latest['version_code'] ?? 0}') ?? 0;
      final notes = '${latest['release_notes'] ?? ''}'.trim();
      final downloadUrl = '${latest['download_url'] ?? ''}'.trim();
      final hasUpdate = (body['update_available'] == true ||
              _isNewerVersion(version, buildNumber, currentVersion, currentBuildNumber)) &&
          downloadUrl.isNotEmpty;
      return UpdateInfo(
        version: version,
        buildNumber: buildNumber,
        notes: notes,
        downloadUrl: downloadUrl,
        sha256: '${latest['sha256'] ?? ''}'.trim().toLowerCase(),
        hasUpdate: hasUpdate,
      );
    }

    // Static latest.json manifest format
    final version = '${body['version'] ?? currentVersion}'.trim();
    final buildNumber = int.tryParse('${body['buildNumber'] ?? 0}') ?? 0;
    final notes = '${body['notes'] ?? ''}'.trim();

    final platformEntry = body[_platformKey];
    if (platformEntry is! Map<String, dynamic>) {
      return UpdateInfo(
        version: version,
        buildNumber: buildNumber,
        notes: notes,
        downloadUrl: '',
        sha256: '',
        hasUpdate: false,
      );
    }

    final downloadUrl = '${platformEntry['url'] ?? ''}'.trim();
    final sha = '${platformEntry['sha256'] ?? ''}'.trim().toLowerCase();
    final hasUpdate = downloadUrl.isNotEmpty &&
        _isNewerVersion(version, buildNumber, currentVersion, currentBuildNumber);

    return UpdateInfo(
      version: version,
      buildNumber: buildNumber,
      notes: notes,
      downloadUrl: downloadUrl,
      sha256: sha,
      hasUpdate: hasUpdate,
    );
  }

  Future<String> downloadAndInstall(
    UpdateInfo info, {
    void Function(double progress, String status)? onProgress,
  }) async {
    if (info.downloadUrl.isEmpty) {
      throw Exception('No download URL available for $_platformKey');
    }

    onProgress?.call(0.0, 'Downloading v${info.version}…');
    final targetDir = await _resolveDownloadDir();
    final ext = Platform.isAndroid
        ? '.apk'
        : (Platform.isWindows ? '.zip' : (Platform.isMacOS ? '.dmg' : '.bin'));
    final filePath =
        '$targetDir${Platform.pathSeparator}hik_tpp_update_${info.version}$ext';
    final file = File(filePath);
    if (await file.exists()) {
      await file.delete();
    }

    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(info.downloadUrl));
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw Exception('Download failed (HTTP ${resp.statusCode})');
      }

      final total = resp.contentLength ?? 0;
      var received = 0;
      final sink = file.openWrite();
      final bytesBuilder = <int>[];

      await for (final chunk in resp.stream) {
        sink.add(chunk);
        if (info.sha256.isNotEmpty) {
          bytesBuilder.addAll(chunk);
        }
        received += chunk.length;
        if (total > 0) {
          final p = (received / total).clamp(0.0, 1.0);
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          final totalMb = (total / (1024 * 1024)).toStringAsFixed(1);
          onProgress?.call(p, 'Downloading $mb / $totalMb MB…');
        } else {
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress?.call(0.0, 'Downloading $mb MB…');
        }
      }
      await sink.flush();
      await sink.close();

      if (info.sha256.isNotEmpty) {
        onProgress?.call(1.0, 'Verifying SHA-256 checksum…');
        final actual = sha256.convert(bytesBuilder).toString().toLowerCase();
        if (actual != info.sha256) {
          await file.delete();
          throw Exception('Checksum mismatch! Expected ${info.sha256}, got $actual');
        }
      }
    } finally {
      client.close();
    }

    if (Platform.isAndroid) {
      onProgress?.call(1.0, 'Launching Android installer…');
      await _androidChannel.invokeMethod('installApk', {'path': filePath});
      return 'Android installer opened for v${info.version}';
    }

    if (Platform.isWindows) {
      onProgress?.call(1.0, 'Applying Windows update and restarting…');
      await _applyWindowsZipUpdate(filePath);
      return 'Restarting to apply v${info.version}…';
    }

    if (Platform.isMacOS) {
      await Process.start('open', [filePath], mode: ProcessStartMode.detached);
      return 'Opened update package: $filePath';
    }

    return 'Downloaded update to: $filePath';
  }

  Future<String> _resolveDownloadDir() async {
    if (Platform.isAndroid) {
      final dir = await _androidChannel.invokeMethod<String>('getUpdateDir');
      if (dir != null && dir.isNotEmpty) return dir;
    }
    return Directory.systemTemp.path;
  }

  Future<void> _applyWindowsZipUpdate(String zipPath) async {
    final exePath = Platform.resolvedExecutable;
    final appDir = File(exePath).parent.path.replaceAll(RegExp(r'\\+$'), '');
    final tempDir = Directory.systemTemp.path.replaceAll(RegExp(r'\\+$'), '');
    final extractDir = '$tempDir\\hik_tpp_update_extracted';
    final scriptPath = '$tempDir\\hik_tpp_apply_update.ps1';
    final batPath = '$tempDir\\hik_tpp_apply_update.cmd';
    final logPath = '$tempDir\\hik_tpp_update.log';

    final script = '''
param([switch]\$Elevated)
\$ErrorActionPreference = 'Stop'
\$log = '$logPath'
\$zip = '$zipPath'
\$extract = '$extractDir'
\$appDir = '$appDir'
\$exe = '$exePath'

function Write-Log([string]\$msg) {
  "[\$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] \$msg" | Out-File -FilePath \$log -Append -Encoding utf8
}

"=== Hik TPP Monitor Updater ===" | Out-File -FilePath \$log -Encoding utf8
Write-Log "PID=$pid AppDir=\$appDir Zip=\$zip Elevated=\$Elevated"

# Test write permission to appDir; self-elevate via UAC if installed under Program Files
try {
  \$probe = Join-Path \$appDir '.hik_update_probe'
  [System.IO.File]::WriteAllText(\$probe, 'ok')
  Remove-Item -Force \$probe -ErrorAction SilentlyContinue
} catch {
  if (-not \$Elevated) {
    Write-Log "AppDir not writable without elevation; relaunching with RunAs..."
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',\$PSCommandPath,'-Elevated')
    exit 0
  }
  Write-Log "ERROR: AppDir still not writable even when elevated: \$_"
}

try {
  Start-Sleep -Seconds 2
  try { Wait-Process -Id $pid -Timeout 12 -ErrorAction SilentlyContinue } catch {}
  Get-Process -Name 'hik_tpp_monitor','CrashServerDamon' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

  # Wait up to 15 seconds for exe file lock to release
  for (\$i = 0; \$i -lt 30; \$i++) {
    try {
      \$fs = [System.IO.File]::Open(\$exe, 'Open', 'ReadWrite', 'None')
      \$fs.Close()
      break
    } catch {
      Start-Sleep -Milliseconds 500
    }
  }

  if (Test-Path \$extract) {
    Remove-Item -Recurse -Force \$extract -ErrorAction SilentlyContinue
  }
  New-Item -ItemType Directory -Force -Path \$extract | Out-Null

  Write-Log "Extracting \$zip -> \$extract"
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory(\$zip, \$extract)
  } catch {
    Write-Log "ZipFile failed (\$_), falling back to Expand-Archive"
    Expand-Archive -Path \$zip -DestinationPath \$extract -Force
  }

  # Auto-detect root folder containing hik_tpp_monitor.exe
  \$srcDir = \$extract
  if (-not (Test-Path (Join-Path \$srcDir 'hik_tpp_monitor.exe'))) {
    \$found = Get-ChildItem -Path \$extract -Filter 'hik_tpp_monitor.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if (\$found) { \$srcDir = \$found.DirectoryName }
  }
  Write-Log "Source dir: \$srcDir"

  # Copy all updated files using robocopy first, then Copy-Item for any remaining
  & robocopy "\$srcDir" "\$appDir" /E /IS /IT /R:8 /W:1 /NFL /NDL /NP | Out-File -FilePath \$log -Append -Encoding utf8
  \$rc = \$LASTEXITCODE
  Write-Log "robocopy exit code: \$rc"
  if (\$rc -ge 8) {
    Write-Log "robocopy reported error (\$rc), retrying with Copy-Item -Force..."
    Copy-Item -Path (Join-Path \$srcDir '*') -Destination \$appDir -Recurse -Force
  }

  Remove-Item -Recurse -Force \$extract -ErrorAction SilentlyContinue
  Remove-Item -Force \$zip -ErrorAction SilentlyContinue
  Write-Log "Update copy finished successfully."
} catch {
  Write-Log "ERROR: \$_"
} finally {
  Write-Log "Relaunching \$exe"
  Start-Process -FilePath \$exe -WorkingDirectory \$appDir
}
''';

    final bat = '@echo off\r\n'
        'start "" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$scriptPath"\r\n';

    await File(scriptPath).writeAsString(script);
    await File(batPath).writeAsString(bat);
    await Process.start(
      'cmd.exe',
      ['/c', batPath],
      mode: ProcessStartMode.detached,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    exit(0);
  }
}
