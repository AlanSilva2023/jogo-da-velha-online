import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'log_service.dart';

// Atualização servida pela VPS do Alan (funciona com o repositório privado).
const String _versaoUrl = 'http://162.35.27.25:4041/versao.json';

class UpdateService {
  static Future<String?> _getCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version; // ex: "1.0.0"
  }

  static Future<Map<String, dynamic>?> _checkGitHubRelease() async {
    final url = Uri.parse(_versaoUrl);
    try {
      await LogService.info('Verificando atualização no servidor');
      final response = await http.get(url).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      await LogService.erro('Servidor retornou status ${response.statusCode} ao verificar versao');
      return null;
    } catch (e, s) {
      await LogService.erro('Erro ao consultar versao no servidor', e, s);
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
    // Mostra que está verificando
    _showStatusDialog(context, 'Verificando atualizações...', 'Aguarde...');

    final current = await _getCurrentVersion();
    await LogService.info('Versão atual do app: $current');

    final release = await _checkGitHubRelease();

    // Fecha o dialog de verificação
    if (!context.mounted) return;
    if (Navigator.of(context, rootNavigator: true).canPop()) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    if (release == null) {
      if (showUpToDate) {
        await LogService.erro('Não foi possível consultar o servidor para verificar atualizações.');
        if (!context.mounted) return;
        _showInfoDialog(context, 'Atualização',
            'Não foi possível verificar atualizações agora. Tente novamente mais tarde.');
      }
      return;
    }

    final tagName = release['version'] as String?;
    final apkUrl = release['apk'] as String?;

    if (tagName == null || apkUrl == null) {
      if (showUpToDate) {
        await LogService.erro('versao.json sem version/apk.');
        if (!context.mounted) return;
        _showInfoDialog(context, 'Atualização',
            'Nenhuma atualização encontrada no servidor.');
      }
      return;
    }

    final isNewer = await _isNewerVersion(tagName, current);
    await LogService.info('Release remoto: $tagName | Versão atual: $current | É mais novo: $isNewer');

    if (!isNewer) {
      if (showUpToDate) {
        _showInfoDialog(context, 'Atualização',
            'Você já está na versão mais recente ($current).');
      }
      return;
    }

    final downloadUrl = apkUrl;
    const fileName = 'jogo-da-velha.apk';

    await LogService.info('Nova versão disponível: $tagName. Iniciando download.');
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
    // Usa o diretório de Downloads público para o instalador do sistema Android
    // conseguir acessar o arquivo APK para instalação
    final dir = await getDownloadsDirectory();
    if (dir == null) {
      await LogService.erro('Não foi possível obter o diretório de downloads.');
      if (!context.mounted) return;
      _showInfoDialog(context, 'Atualização', 'Erro ao acessar pasta de downloads.');
      return;
    }

    final filePath = '${dir.path}/$fileName';
    final file = File(filePath);

    try {
      // Dialog de progresso
      _showStatusDialog(context, 'Baixando atualização...', 'Iniciando...');

      await LogService.info('Baixando APK: $url');

      final client = http.Client();
      final request = await client.send(http.Request('GET', Uri.parse(url)));
      final contentLength = request.contentLength ?? 0;
      final stream = request.stream;
      final sink = file.openWrite();
      int baixado = 0;

      await for (final bytes in stream) {
        sink.add(bytes);
        baixado += bytes.length;
        final progresso = contentLength > 0
            ? (baixado / contentLength) * 100
            : 0;
        await LogService.info(
            'Download: $baixado / $contentLength bytes (${progresso.toStringAsFixed(1)}%)');
      }

      await sink.flush();
      await sink.close();

      await LogService.info('Download concluído: $filePath (${file.lengthSync()} bytes)');

      // Fecha dialog de progresso e mostra instalando
      if (!context.mounted) return;
      if (Navigator.of(context, rootNavigator: true).canPop()) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      _showStatusDialog(context, 'Instalando atualização...', 'Abrindo instalador do sistema...');

      if (Platform.isAndroid) {
        try {
          await _installApk(filePath);
          await LogService.info('Instalador do sistema iniciado para: $filePath');
          if (!context.mounted) return;
          if (Navigator.of(context, rootNavigator: true).canPop()) {
            Navigator.of(context, rootNavigator: true).pop();
          }
        } catch (e, s) {
          await LogService.erro('Erro ao iniciar instalador do APK', e, s);
          if (!context.mounted) return;
          if (Navigator.of(context, rootNavigator: true).canPop()) {
            Navigator.of(context, rootNavigator: true).pop();
          }
          _showInfoDialog(context, 'Atualização',
              'APK baixado em ${filePath}. Abra o gerenciador de arquivos e toque nele para instalar.');
        }
      }
    } catch (e, s) {
      await LogService.erro('Erro ao baixar o APK', e, s);
      if (!context.mounted) return;
      if (Navigator.of(context, rootNavigator: true).canPop()) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      _showInfoDialog(context, 'Atualização', 'Erro ao baixar o APK. Verifique sua conexão e tente novamente.');
    }
  }

  static Future<void> _installApk(String filePath) async {
    if (!Platform.isAndroid) return;
    try {
      const channel = MethodChannel('com.example.jogo_da_velha/update');
      await channel.invokeMethod('installApk', {'filePath': filePath});
    } catch (e) {
      await LogService.erro('Erro ao chamar instalador nativo', e);
      rethrow;
    }
  }

  /// Exibe um dialog de status (sem botões, só mensagem + loading).
  static void _showStatusDialog(BuildContext context, String titulo, String mensagem) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(titulo),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(mensagem),
              const SizedBox(height: 16),
              const CircularProgressIndicator(),
            ],
          ),
        );
      },
    );
  }

  /// Exibe um dialog simples com OK.
  static Future<void> _showInfoDialog(BuildContext context, String title,
      String message) async {
    return showDialog(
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
