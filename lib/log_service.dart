import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Sistema de log local do aplicativo.
/// Salva erros e eventos em um arquivo de texto no armazenamento do dispositivo,
/// permitindo acompanhar o que está acontecendo (ex: falhas de atualização).
/// No Flutter Web o path_provider não tem implementação, então a gravação é
/// ignorada nessa plataforma para evitar MissingPluginException.
class LogService {
  static File? _logFile;
  static bool _initialized = false;

  static bool get _isWeb => kIsWeb;

  static Future<File> _getLogFile() async {
    if (_logFile != null) return _logFile!;
    final dir = await getApplicationDocumentsDirectory();
    _logFile = File('${dir.path}/velha_app_log.txt');
    return _logFile!;
  }

  static Future<void> _init() async {
    if (_initialized || _isWeb) return;
    await _getLogFile();
    _initialized = true;
  }

  /// Grava uma entrada de log com timestamp.
  static Future<void> gravar({
    required String nivel, // INFO, ERRO, AVISO
    required String mensagem,
  }) async {
    if (_isWeb) return; // path_provider sem implementação na web
    await _init();
    final arquivo = await _getLogFile();
    final agora = DateTime.now();
    final entrada =
        '[${agora.toIso8601String()}] [$nivel] $mensagem\n';
    try {
      await arquivo.writeAsString(entrada, mode: FileMode.append);
    } catch (_) {
      // Se não conseguir gravar no arquivo, ignora para não travar o app.
    }
  }

  /// Grava um erro com exceção e stack trace opcionais.
  static Future<void> erro(String mensagem,
      [Object? exception, StackTrace? stackTrace]) async {
    if (_isWeb) return;
    final detalhes = exception != null ? '\nExceção: $exception' : '';
    final pilha = stackTrace != null ? '\nStackTrace: $stackTrace' : '';
    await gravar(
      nivel: 'ERRO',
      mensagem: '$mensagem$detalhes$pilha',
    );
  }

  /// Grava um evento informativo.
  static Future<void> info(String mensagem) async {
    if (_isWeb) return;
    await gravar(
      nivel: 'INFO',
      mensagem: mensagem,
    );
  }

  /// Lê todo o conteúdo do log.
  static Future<String> lerLogs() async {
    if (_isWeb) return 'Log não disponível na web.';
    await _init();
    final arquivo = await _getLogFile();
    if (!await arquivo.exists()) return 'Nenhum log encontrado.';
    return arquivo.readAsString();
  }

  /// Limpa o arquivo de log.
  static Future<void> limpar() async {
    if (_isWeb) return;
    await _init();
    final arquivo = await _getLogFile();
    if (await arquivo.exists()) await arquivo.delete();
  }
}
