// Import condicional: dart:html só existe na web e quebra a
// compilação do aplicativo Android se importado direto no main.
export 'platform_html_stub.dart'
    if (dart.library.html) 'platform_html_web.dart';
