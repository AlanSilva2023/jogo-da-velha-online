import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

// ==================== CONFIGURE AQUI ====================
// Repositório GitHub onde os releases (com o APK) são publicados.
const String _githubRepo = 'AlanSilva2023/jogo-da-velha-online';
// =======================================================

class UpdateService {
  static Future<String?> _getCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version; // ex: "1.0.0"
  }

  static Future<Map<String, dynamic>?> _checkGitHubRelease() async {
    final url =
        Uri.parse('https://api.github.com/repos/$_githubRepo/releases/latest');
    try {
      final response = await http.get(
        url,
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _isNewerVersion(
      String? remote, String? current) async {
    if (remote == null || current == null) return false;
    final r = remote.startsWith('v') ? remote.substring(1) : remote;
    final c = current.startsWith('v') ? current.substring(1) : current;
    return _compareVersions(r, c) > 0;
  }

  static int _compareVersions(String a, String b) {
    final pa = a.split('.').map(int.tryParse).map((e) => e ?? 0).toList();
    final pb = b.split('.').map(int.tryParse).map((e) => e ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va < vb) return -1;
      if (va > vb) return 1;
    }
    return 0;
  }

  static Future<void> checkForUpdates({
    required BuildContext context,
    bool showUpToDate = true,
  }) async {
    final current = await _getCurrentVersion();
    final release = await _checkGitHubRelease();
    if (release == null) {
      if (showUpToDate) {
        _showInfoDialog(context, 'Atualização',
            'Não foi possível verificar atualizações agora. Tente novamente mais tarde.');
      }
      return;
    }

    final tagName = release['tag_name'] as String?;
    final assets = release['assets'] as List?;

    if (tagName == null || assets == null || assets.isEmpty) {
      if (showUpToDate) {
        _showInfoDialog(context, 'Atualização',
            'Nenhum release com APK encontrado no GitHub.');
      }
      return;
    }

    final isNewer = await _isNewerVersion(tagName, current);
    if (!isNewer) {
      if (showUpToDate) {
        _showInfoDialog(context, 'Atualização',
            'Você já está na versão mais recente ($current).');
      }
      return;
    }

    // Encontra o asset .apk
    Map<String, dynamic>? apkAsset;
    for (final a in assets) {
      final name = a['name'] as String?;
      if (name != null && name.endsWith('.apk')) {
        apkAsset = a as Map<String, dynamic>;
        break;
      }
    }

    if (apkAsset == null) {
      if (showUpToDate) {
        _showInfoDialog(context, 'Atualização',
            'Nenhum APK encontrado no release mais recente.');
      }
      return;
    }

    final downloadUrl = apkAsset['browser_download_url'] as String?;
    final fileName = apkAsset['name'] as String?;

    if (downloadUrl == null || fileName == null) return;

    _promptUpdate(context, tagName, downloadUrl, fileName, current ?? 'desconhecida');
  }

  static void _promptUpdate(BuildContext context, String newVersion,
      String downloadUrl, String fileName, String currentVersion) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Nova versão disponível'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Versão atual: $currentVersion'),
              const SizedBox(height: 8),
              Text('Nova versão: $newVersion'),
              const SizedBox(height: 8),
              const Text('Deseja baixar e instalar agora?'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Não agora'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _downloadAndInstall(context, downloadUrl, fileName);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D28D9),
                foregroundColor: Colors.white,
              ),
              child: const Text('Atualizar'),
            ),
          ],
        );
      },
    );
  }

  static Future<void> _downloadAndInstall(
      BuildContext context, String url, String fileName) async {
    if (Platform.isAndroid) {
      final status = await Permission.storage.request();
      if (!status.isGranted) {
        _showInfoDialog(context, 'Atualização',
            'Permissão de armazenamento não concedida. Não é possível atualizar.');
        return;
      }
    }

    final dir = await getDownloadsDirectory();
    final filePath = '${dir!.path}/$fileName';
    final file = File(filePath);

    try {
      final request = await http.Client().send(
        http.Request('GET', Uri.parse(url)),
      );
      final stream = request.stream;
      final sink = file.openWrite();

      await for (final bytes in stream) {
        sink.add(bytes);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      _showInfoDialog(context, 'Atualização', 'Erro ao baixar o APK.');
      return;
    }

    if (Platform.isAndroid) {
      try {
        await _installApk(filePath);
      } catch (_) {
        _showInfoDialog(context, 'Atualização',
            'APK baixado em Downloads/$fileName. Abra o gerenciador de arquivos e toque nele para instalar.');
      }
    }
  }

  static Future<void> _installApk(String filePath) async {
    if (!Platform.isAndroid) return;
    final uri = Uri.file(filePath);
    await Process.run('am', [
      'start',
      '-a',
      'android.intent.action.VIEW',
      '-d',
      uri.toString(),
      '-t',
      'application/vnd.android.package-archive',
      '--activity-clear-task',
    ]);
  }

  static void _showInfoDialog(BuildContext context, String title,
      String message) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }
}
