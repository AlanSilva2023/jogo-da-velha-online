// Na web: detecta https e avisa ao fechar a aba.
import 'dart:html' as html;

bool get isHttps => html.window.location.protocol == 'https:';

void registrarDesconexaoAoFechar(void Function() aoFechar) {
  html.window.onBeforeUnload.listen((_) => aoFechar());
  html.window.onUnload.listen((_) => aoFechar());
}
