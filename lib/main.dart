import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'platform_html.dart' as platform;
import 'update_service.dart';
import 'log_service.dart';

// ==================== CONFIGURAÇÃO DA API ====================
// WebSocket da API do jogo da velha na VPS
// Em HTTPS (wss://) usa a porta 443 (nginx SSL), em HTTP (ws://) usa a porta 4041
// Isso evita SecurityError quando a página é carregada via HTTPS.
String _getWsUrl() {
  if (kIsWeb) {
    final isSecure = platform.isHttps;
    return '${isSecure ? 'wss' : 'ws'}://162.35.27.25${isSecure ? '' : ':4041'}/ws';
  }
  return 'ws://162.35.27.25:4041/ws';
}
// ============================================================

void main() {
  runApp(const JogoDaVelhaApp());
}

class JogoDaVelhaApp extends StatelessWidget {
  const JogoDaVelhaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jogo da Velha',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6D28D9)),
      ),
      home: const JogoDaVelhaPage(),
    );
  }
}

class JogoDaVelhaPage extends StatefulWidget {
  const JogoDaVelhaPage({super.key});

  @override
  State<JogoDaVelhaPage> createState() => _JogoDaVelhaPageState();
}

enum _ModoJogo { localPvP, localCpu, online }

class _JogoDaVelhaPageState extends State<JogoDaVelhaPage> with WidgetsBindingObserver {
  // ---------- Estado geral ----------
  _ModoJogo? _modo;
  int _dificuldadeCpu = 1; // 0=facil, 1=medio, 2=dificil
  bool _mostrandoLogin = false;
  bool _mostrandoLobby = false;

  // ---------- Estado jogo local ----------
  final List<bool?> _tabuleiro = List.filled(9, null);
  bool _vezX = true;
  int _placarX = 0;
  int _placarO = 0;
  int _empates = 0;
  bool _jogoAtivo = true;
  String? _vencedor;
  String? _nomeJogadorLocal;

  static const List<List<int>> _linhasVencedoras = [
    [0, 1, 2],
    [3, 4, 5],
    [6, 7, 8],
    [0, 3, 6],
    [1, 4, 7],
    [2, 5, 8],
    [0, 4, 8],
    [2, 4, 6],
  ];

  // ---------- Estado WebSocket / online ----------
  WebSocketChannel? _channel;
  StreamSubscription? _wsSubscription;
  bool _conectando = false;
  bool _conectado = false;
  String _msgStatus = '';
  String _erroWs = '';

  String? _userId;
  String? _userName;
  String? _gameId;
  String? _meuSimbolo; // 'X' ou 'O'
  String? _oponente;
  final List<String?> _tabuleiroOnline = List.filled(9, null);
  bool _vezOnline = true;
  bool _jogoOnlineAtivo = true;
  String? _vencedorOnline;

  // Lista de usuários online (lobby)
  final List<Map<String, dynamic>> _usuariosOnline = [];
  TextEditingController _loginNomeCtrl = TextEditingController();
  TextEditingController _loginSenhaCtrl = TextEditingController();
  TextEditingController _loginEmailCtrl = TextEditingController();
  bool _temEmailRecuperacao = false;
  String? _credNome;
  String? _credSenha; // so em memoria, para re-login apos reconexao
  String? _emailRecuperacaoMascarado;
  TextEditingController _inviteNomeCtrl = TextEditingController();

  bool _montado = false;

  // ---------- Timer de reconexão ----------
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  int _tentativasReconexao = 0;

  @override
  void initState() {
    super.initState();
    _montado = true;
    WidgetsBinding.instance.addObserver(this);
    _conectarWebSocket();
    _iniciarHeartbeat();
    _registrarDesconexaoAoFecharNavegador();
  }

  void _registrarDesconexaoAoFecharNavegador() {
    if (!kIsWeb) return;
    platform.registrarDesconexaoAoFechar(() {
      try {
        _channel?.sink.close();
      } catch (_) {}
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      if (_montado && _userId != null && _conectado) {
        _enviarWs({'type': 'get_online'});
      }
      if (_montado && _userId != null && !_conectado && !_conectando) {
        _conectarWebSocket();
      }
    }
  }

  @override
  void dispose() {
    _montado = false;
    WidgetsBinding.instance.removeObserver(this);
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    _wsSubscription?.cancel();
    _channel?.sink.close();
    _loginNomeCtrl.dispose();
    _loginSenhaCtrl.dispose();
    _loginEmailCtrl.dispose();
    _inviteNomeCtrl.dispose();
    super.dispose();
  }

  // ==================== WEBSOCKET ====================

  Future<void> _conectarWebSocket() async {
    print('CLIENTE: _conectarWebSocket chamado - conectado=$_conectado, conectando=$_conectando, montado=$_montado');
    if (!_montado || _conectando) {
      print('CLIENTE: _conectarWebSocket abortado - não montado ou já conectando');
      return;
    }
    try { await _wsSubscription?.cancel(); } catch (_) {}
    try { await _channel?.sink.close(); } catch (_) {}
    setState(() {
      _conectando = true;
      _erroWs = '';
      _msgStatus = 'Conectando ao servidor...';
    });

    try {
      await LogService.info('Conectando WebSocket: ${_getWsUrl()}');
      print('CLIENTE: Chamando WebSocketChannel.connect(${_getWsUrl()})');
      final channel = WebSocketChannel.connect(Uri.parse(_getWsUrl()));
      _channel = channel;

      _wsSubscription = channel.stream.listen(
        (dynamic mensagem) => _tratarMensagemWs(mensagem),
        onError: (erro, stackTrace) {
          if (!_montado) return;
          _erroWs = 'Erro de conexão WebSocket';
          _msgStatus = 'Erro de conexão';
          print('CLIENTE: Erro WebSocket - $erro');
          print('CLIENTE: Stack trace - $stackTrace');
          setState(() {});
          LogService.erro('Erro WebSocket', erro, stackTrace);
          _tentarReconectar();
        },
        onDone: () {
          if (!_montado) return;
          _conectado = false;
          _msgStatus = 'Desconectado do servidor';
          print('CLIENTE: WebSocket fechado pelo servidor');
          setState(() {});
          LogService.info('WebSocket fechado pelo servidor');
          _tentarReconectar();
        },
      );

      if (!_montado) return;
      setState(() {
        _conectando = false;
        _conectado = true;
        _msgStatus = 'Conectado ao servidor';
        _erroWs = '';
        _tentativasReconexao = 0;
      });
      print('CLIENTE: WebSocket conectado com sucesso - _conectado=$_conectado');
      if (_credNome != null && _credSenha != null) {
        _enviarWs({'type': 'login', 'name': _credNome, 'password': _credSenha});
      }
      await LogService.info('WebSocket conectado com sucesso');
    } catch (e, s) {
      print('CLIENTE: Exceção ao conectar WebSocket - $e');
      print('CLIENTE: Stack trace - $s');
      if (!_montado) return;
      setState(() {
        _conectando = false;
        _erroWs = 'Não foi possível conectar ao servidor: $e';
        _msgStatus = 'Erro de conexão';
      });
      await LogService.erro('Falha ao conectar WebSocket', e, s);
      _tentarReconectar();
    }
  }

  void _tentarReconectar() {
    if (!_montado || _conectado) return;
    if (_tentativasReconexao >= 10) {
      setState(() {
        _msgStatus = 'Servidor indisponível. Tente novamente mais tarde.';
      });
      return;
    }
    _tentativasReconexao++;
    final delay = Duration(seconds: _tentativasReconexao.clamp(1, 10));
    _reconnectTimer = Timer(delay, () {
      if (!_montado) return;
      setState(() {
        _msgStatus = 'Reconectando... (tentativa $_tentativasReconexao)';
      });
      _conectarWebSocket();
    });
  }

  void _enviarWs(Map<String, dynamic> dados) {
    print('CLIENTE: _enviarWs - tipo=${dados['type']}, conectado=$_conectado, channelSink=${_channel?.sink != null}');
    if (_channel?.sink != null && _conectado) {
      _channel!.sink.add(jsonEncode(dados));
      print('CLIENTE: _enviarWs - mensagem enviada com sucesso: ${jsonEncode(dados)}');
    } else {
      print('CLIENTE: _enviarWs - FALHA ao enviar: não está conectado');
      LogService.erro('Tentativa de enviar WebSocket sem conexão: ${dados['type']}');
    }
  }

  void _tratarMensagemWs(dynamic mensagem) {
    if (!_montado) return;
    Map<String, dynamic> data;
    try {
      data = jsonDecode(mensagem.toString()) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final tipo = data['type'] as String?;
    LogService.info('WS recebido: tipo=$tipo');

    setState(() {
      switch (tipo) {
        case 'ok':
          _msgStatus = data['message'] ?? '';
          if (data['userId'] != null) {
            // Login bem-sucedido
            _userId = data['userId'];
            _userName = data['name'];
            _temEmailRecuperacao = data['hasEmail'] == true;
            _emailRecuperacaoMascarado = data['email'] as String?;
            _nomeJogadorLocal = data['name'];
            _msgStatus = 'Conectado como $_userName';
            // Limpa os campos de usuário e senha após o login
            _loginNomeCtrl.clear();
            _loginSenhaCtrl.clear();
            if (!_mostrandoLobby && _gameId == null) _abrirLobby();
            _enviarWs({'type': 'get_online'});
          } else {
            // Registro / recuperação / conta: mensagem do servidor
            _msgStatus = data['message'] ?? 'Conta criada! Faça login.';
            _loginSenhaCtrl.clear();
            if (data.containsKey('hasEmail')) {
              _temEmailRecuperacao = data['hasEmail'] == true;
              _emailRecuperacaoMascarado = data['email'] as String?;
            }
            _announce(_msgStatus);
          }
          break;
        case 'account_deleted':
          _credNome = null; _credSenha = null;
          _msgStatus = data['message'] ?? 'Conta apagada.';
          _userId = null;
          _userName = null;
          _gameId = null;
          _temEmailRecuperacao = false;
          _emailRecuperacaoMascarado = null;
          _mostrandoLobby = false;
          _mostrandoLogin = true;
          _announce(_msgStatus);
          break;
        case 'error':
          _erroWs = data['message'] ?? 'Erro';
          _msgStatus = 'Erro: $_erroWs';
          LogService.erro('Erro do servidor: $_erroWs');
          break;
        case 'online':
          final lista = data['users'] as List? ?? [];
          _usuariosOnline.clear();
          for (final u in lista) {
            _usuariosOnline.add(Map<String, dynamic>.from(u));
          }
          break;
        case 'invite_received':
          _msgStatus = 'Convite de ${data['from']}';
          _mostrarConvite(data['from'], data['gameId']);
          break;
        case 'invite_accepted':
          _gameId = data['gameId'];
          _meuSimbolo = data['you'];
          _oponente = data['opponent'];
          print('CLIENTE: invite_accepted - gameId=$_gameId, meuSimbolo=$_meuSimbolo, oponente=$_oponente');
          _iniciarPartidaOnline();
          break;
        case 'game_start':
          _gameId = data['gameId'];
          _meuSimbolo = data['you'];
          _oponente = data['opponent'];
          _iniciarPartidaOnline();
          break;
        case 'move_made':
          if (data['gameId'] != _gameId) break;
          final pos = data['position'] as int?;
          final player = data['player'] as String?;
          final board = data['board'] as List?;
          final turn = data['turn'] as String?;
          if (pos != null && board != null) {
            setState(() {
              _tabuleiroOnline.clear();
              _tabuleiroOnline.addAll(List<String?>.from(board));
              _vezOnline = turn == _meuSimbolo;
            });
            _checarFimOnline(data);
          }
          break;
        case 'game_over':
          if (data['gameId'] != _gameId) break;
          _vencedorOnline = data['winner'];
          _jogoOnlineAtivo = false;
          final board = data['board'] as List?;
          if (board != null) {
            _tabuleiroOnline.clear();
            _tabuleiroOnline.addAll(List<String?>.from(board));
          }
          setState(() {});
          break;
        case 'opponent_left':
          _msgStatus = 'O oponente saiu da partida';
          _jogoOnlineAtivo = false;
          _gameId = null;
          _meuSimbolo = null;
          _oponente = null;
          _tabuleiroOnline.fillRange(0, 9, null);
          setState(() {});
          break;
        case 'pong':
          // Resposta do heartbeat - conexão está ativa
          break;
        default:
          // Trata mensagens de estado do jogo (game.toJson do servidor)
          // que não têm campo 'type' mas contêm gameId e board
          final msgGameId = data['gameId'] as String?;
          if (msgGameId != null && (_gameId == null || msgGameId == _gameId)) {
            // Se ainda não temos _gameId (game.toJson chegou antes do invite_accepted),
            // definimos a partir desta mensagem
            if (_gameId == null) {
              _gameId = msgGameId;
              print('CLIENTE: gameId definido a partir de game.toJson: $_gameId');
            }
            final board = data['board'] as List?;
            final turn = data['turn'] as String?;
            final you = data['you'] as String?;
            final opponent = data['opponent'] as String?;
            final winner = data['winner'] as String?;
            final over = data['over'] as bool?;
            if (board != null) {
              _tabuleiroOnline.clear();
              _tabuleiroOnline.addAll(List<String?>.from(board));
            }
            if (turn != null) {
              _vezOnline = turn == _meuSimbolo;
            }
            if (you != null) _meuSimbolo = you;
            if (opponent != null) _oponente = opponent;
            if (winner != null) _vencedorOnline = winner;
            if (over == true) _jogoOnlineAtivo = false;
            print('CLIENTE: game.toJson processado - gameId=$_gameId, board=$board, turn=$turn, you=$you, opponent=$opponent, ativo=$_jogoOnlineAtivo');
            // Garante que o modo online esteja ativo
            if (_modo != _ModoJogo.online) {
              setState(() {
                _modo = _ModoJogo.online;
                _jogoOnlineAtivo = true;
                _vencedorOnline = null;
              });
            } else {
              setState(() {});
            }
            _checarFimOnline(data);
          }
          break;
      }
    });
  }

  void _mostrarConvite(String from, String gameId) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Convite recebido'),
        content: Text('$from convida você para jogar da velha. Aceitar?'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _enviarWs({
                'type': 'invite_response',
                'inviter': from,
                'accept': false,
                'gameId': gameId,
              });
            },
            child: const Text('Recusar'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _enviarWs({
                'type': 'invite_response',
                'inviter': from,
                'accept': true,
                'gameId': gameId,
              });
            },
            child: const Text('Aceitar'),
          ),
        ],
      ),
    );
  }

  void _iniciarPartidaOnline() {
    _tabuleiroOnline.fillRange(0, 9, null);
    _vezOnline = _meuSimbolo == 'X';
    _jogoOnlineAtivo = true;
    _vencedorOnline = null;
    setState(() {
      _modo = _ModoJogo.online;
      _msgStatus = 'Partida vs $_oponente — Você é $_meuSimbolo';
    });
    print('CLIENTE: Partida iniciada - modo=online, gameId=$_gameId, eu=$_meuSimbolo, oponente=$_oponente');
  }

  void _abrirLobby() {
    setState(() {
      _mostrandoLogin = false;
      _mostrandoLobby = true;
      _msgStatus = 'Lobby — usuários online';
    });
  }

  void _iniciarHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_montado && _conectado && _channel?.sink != null) {
        _channel!.sink.add(jsonEncode({'type': 'ping'}));
      }
    });
  }

  void _sairDoJogoOnline() {
    if (_gameId != null) {
      _enviarWs({'type': 'leave'});
    }
    setState(() {
      _gameId = null;
      _meuSimbolo = null;
      _oponente = null;
      _tabuleiroOnline.fillRange(0, 9, null);
      _jogoOnlineAtivo = true;
      _vencedorOnline = null;
      _modo = null;
      _mostrandoLobby = false;
      _msgStatus = 'Lobby';
    });
  }

  // ==================== LOGIN / REGISTRO ====================

  void _fazerLogin(bool registrar) {
    final nome = _loginNomeCtrl.text.trim();
    final senha = _loginSenhaCtrl.text.trim();
    if (nome.isEmpty || senha.isEmpty) {
      setState(() {
        _erroWs = 'Nome e senha são obrigatórios';
      });
      return;
    }
    if (!registrar) { _credNome = nome; _credSenha = senha; }
    _enviarWs({
      'type': registrar ? 'register' : 'login',
      'name': nome,
      'password': senha,
      if (registrar && _loginEmailCtrl.text.trim().isNotEmpty)
        'email': _loginEmailCtrl.text.trim(),
      'savePassword': true,
    });
  }

  // ---------- Esqueci minha senha ----------
  void _dialogoEsqueciSenha() {
    final nomeCtrl = TextEditingController(text: _loginNomeCtrl.text.trim());
    final codigoCtrl = TextEditingController();
    final novaSenhaCtrl = TextEditingController();
    var codigoPedido = false;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Recuperar senha'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                    'Informe seu nome de usuário. Enviaremos um código de 6 dígitos para o Gmail cadastrado na conta.'),
                const SizedBox(height: 12),
                TextField(
                  controller: nomeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome de usuário',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (codigoPedido) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: codigoCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Código recebido no Gmail',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: novaSenhaCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Nova senha',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            if (!codigoPedido)
              ElevatedButton(
                onPressed: () {
                  if (nomeCtrl.text.trim().isEmpty) return;
                  _enviarWs({
                    'type': 'forgot_password',
                    'name': nomeCtrl.text.trim(),
                  });
                  setDialogState(() => codigoPedido = true);
                },
                child: const Text('Enviar código'),
              )
            else
              ElevatedButton(
                onPressed: () {
                  _enviarWs({
                    'type': 'reset_password',
                    'name': nomeCtrl.text.trim(),
                    'code': codigoCtrl.text.trim(),
                    'newPassword': novaSenhaCtrl.text.trim(),
                  });
                  Navigator.of(ctx).pop();
                },
                child: const Text('Trocar senha'),
              ),
          ],
        ),
      ),
    );
  }

  // ---------- Gmail de recuperação (já logado) ----------
  void _dialogoEmailRecuperacao() {
    final emailCtrl = TextEditingController();
    final senhaCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gmail de recuperação'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_temEmailRecuperacao
                  ? 'Gmail atual: ${_emailRecuperacaoMascarado ?? ''}. Para trocar, informe o novo Gmail e sua senha. Deixe o Gmail vazio para remover.'
                  : 'Cadastre um Gmail para recuperar a senha se esquecer. Informe o Gmail e sua senha atual.'),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Gmail de recuperação',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: senhaCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Sua senha atual',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              _enviarWs({
                'type': 'update_email',
                'email': emailCtrl.text.trim(),
                'password': senhaCtrl.text.trim(),
              });
              Navigator.of(ctx).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  // ---------- Apagar minha conta ----------
  void _dialogoApagarConta() {
    final senhaCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apagar minha conta'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'Tem certeza? Seu usuário e o Gmail de recuperação serão apagados do servidor e não dá para desfazer. Para confirmar, digite sua senha.'),
              const SizedBox(height: 12),
              TextField(
                controller: senhaCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Sua senha',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              _enviarWs({
                'type': 'delete_account',
                'password': senhaCtrl.text.trim(),
              });
              Navigator.of(ctx).pop();
            },
            child: const Text('Apagar conta'),
          ),
        ],
      ),
    );
  }

  // ==================== JOGO LOCAL ====================

  // ==================== JOGO LOCAL ====================

  void _jogarLocal(int indice) {
    if (!_jogoAtivo || _tabuleiro[indice] != null) return;

    // Marca a jogada (X = true, O = false) baseado na vez atual
    setState(() {
      _tabuleiro[indice] = _vezX; // true = X, false = O
      _vezX = !_vezX; // alterna a vez
      _checarEResultadoLocal();
    });

    // Anuncia a jogada para o TalkBack
    final simbolo = _vezX ? 'O' : 'X'; // simbolo que acabou de jogar (já invertido)
    final linha = (indice ~/ 3) + 1;
    final coluna = (indice % 3) + 1;
    final nomeAnuncio = simbolo == 'X' ? '$_nomeJogadorLocal' : 'Computador';
    _announce('$nomeAnuncio jogou na linha $linha, coluna $coluna.');

    // Se for modo contra o computador e o jogo ainda estiver ativo, a CPU joga
    if (_modo == _ModoJogo.localCpu && _jogoAtivo && !_vezX) {
      _cpuJogar();
    }
  }

  void _cpuJogar() {
    if (!_jogoAtivo || _modo != _ModoJogo.localCpu) return;

    final vazias = _tabuleiro
        .asMap()
        .entries
        .where((e) => e.value == null)
        .map((e) => e.key)
        .toList();
    if (vazias.isEmpty) return;

    int indiceEscolhido;

    if (_dificuldadeCpu == 0) {
      indiceEscolhido = vazias[DateTime.now().millisecondsSinceEpoch % vazias.length];
    } else if (_dificuldadeCpu == 1) {
      if (DateTime.now().millisecondsSinceEpoch % 2 == 0) {
        indiceEscolhido = vazias[DateTime.now().millisecondsSinceEpoch % vazias.length];
      } else {
        indiceEscolhido = _melhorJogadaMinimax();
      }
    } else {
      indiceEscolhido = _melhorJogadaMinimax();
    }

    if (indiceEscolhido < 0 || indiceEscolhido > 8) return;

    // CPU joga O diretamente
    setState(() {
      _tabuleiro[indiceEscolhido] = false; // O
      _vezX = true; // passa vez de volta para o usuário X
      _checarEResultadoLocal();
    });

    // Anuncia a jogada do computador para o TalkBack
    final linha = (indiceEscolhido ~/ 3) + 1;
    final coluna = (indiceEscolhido % 3) + 1;
    _announce('Computador jogou O na linha $linha, coluna $coluna.');

    // Anuncia a vez do usuário se o jogo continuar
    if (_jogoAtivo) {
      _announce('Sua vez. Você joga X.');
    }
  }

  String? _avaliarResultadoTabuleiro(List<bool?> tab) {
    for (final linha in _linhasVencedoras) {
      final a = tab[linha[0]];
      final b = tab[linha[1]];
      final c = tab[linha[2]];
      if (a != null && a == b && b == c) {
        return a ? 'X' : 'O';
      }
    }
    if (!tab.contains(null)) {
      return 'draw';
    }
    return null;
  }

  void _checarEResultadoLocal() {
    final resultado = _avaliarResultadoTabuleiro(_tabuleiro);
    if (resultado == null) return;

    _jogoAtivo = false;
    _vencedor = resultado;
    if (resultado == 'draw') {
      _empates++;
      _announce('Empate! Ninguém venceu.');
    } else if (resultado == 'X') {
      _placarX++;
      _announce('Você venceu! $_nomeJogadorLocal ganhou.');
    } else if (resultado == 'O') {
      _placarO++;
      _announce('O computador venceu!');
    }
  }

  void _reiniciarLocal() {
    setState(() {
      for (int i = 0; i < _tabuleiro.length; i++) {
        _tabuleiro[i] = null;
      }
      _vezX = true;
      _jogoAtivo = true;
      _vencedor = null;
      _nomeJogadorLocal = _userName ?? 'Jogador';
    });
  }

  /// Volta ao menu principal, limpando o estado do jogo atual (qualquer modo).
  void _voltarAoMenuPrincipal() {
    // Se estiver em partida online, notifica o servidor antes de sair
    if (_gameId != null) {
      _enviarWs({'type': 'leave'});
    }
    setState(() {
      _modo = null;
      _mostrandoLobby = false;
      _mostrandoLogin = false;
      _gameId = null;
      _meuSimbolo = null;
      _oponente = null;
      _tabuleiroOnline.fillRange(0, 9, null);
      _jogoOnlineAtivo = true;
      _vencedorOnline = null;
      _vezOnline = true;
      for (int i = 0; i < _tabuleiro.length; i++) {
        _tabuleiro[i] = null;
      }
      _vezX = true;
      _jogoAtivo = true;
      _vencedor = null;
      _placarX = 0;
      _placarO = 0;
      _empates = 0;
      _nomeJogadorLocal = null;
      _msgStatus = 'Menu principal';
    });
  }

  /// Anuncia uma mensagem para leitores de tela (TalkBack/VoiceOver).
  /// Usa um Semantics widget com label dinâmico para forçar o anuncio.
  String _textoAnuncio = '';

  void _announce(String mensagem) {
    setState(() {
      _textoAnuncio = mensagem;
    });
  }

  // ==================== SELEÇÃO DE DIFICULDADE CPU ====================

  void _mostrarSelecaoDificuldade() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Dificuldade'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.sentiment_very_dissatisfied, color: Colors.green),
              title: const Text('Fácil'),
              subtitle: const Text('O computador joga aleatoriamente'),
              onTap: () {
                Navigator.pop(ctx);
                _iniciarJogoVsCpu(0);
              },
            ),
            ListTile(
              leading: const Icon(Icons.sentiment_neutral, color: Colors.orange),
              title: const Text('Médio'),
              subtitle: const Text('O computador joga meio a meio'),
              onTap: () {
                Navigator.pop(ctx);
                _iniciarJogoVsCpu(1);
              },
            ),
            ListTile(
              leading: const Icon(Icons.sentiment_very_satisfied, color: Colors.red),
              title: const Text('Difícil'),
              subtitle: const Text('O computador joga perfeitamente (Minimax)'),
              onTap: () {
                Navigator.pop(ctx);
                _iniciarJogoVsCpu(2);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _iniciarJogoVsCpu(int dificuldade) {
    setState(() {
      _dificuldadeCpu = dificuldade;
      _modo = _ModoJogo.localCpu;
      for (int i = 0; i < _tabuleiro.length; i++) {
        _tabuleiro[i] = null;
      }
      _vezX = true;
      _jogoAtivo = true;
      _vencedor = null;
      _nomeJogadorLocal = _userName ?? 'Jogador';
    });
  }

  // ==================== IA COMPUTADOR (MINIMAX) ====================

  int _avaliarTabuleiro(List<bool?> tab) {
    for (final linha in _linhasVencedoras) {
      final a = tab[linha[0]];
      final b = tab[linha[1]];
      final c = tab[linha[2]];
      if (a != null && a == b && b == c) {
        return a == false ? 10 : -10;
      }
    }
    return 0;
  }

  bool _tabuleiroCheio(List<bool?> tab) {
    return !tab.contains(null);
  }

  int _minimax(List<bool?> tab, int profundidade, bool maximizando, int alfa, int beta) {
    int score = _avaliarTabuleiro(tab);
    if (score == 10) return score - profundidade;
    if (score == -10) return score + profundidade;
    if (_tabuleiroCheio(tab)) return 0;

    if (maximizando) {
      int melhor = -999;
      for (int i = 0; i < 9; i++) {
        if (tab[i] == null) {
          tab[i] = false;
          int valor = _minimax(tab, profundidade + 1, false, alfa, beta);
          tab[i] = null;
          melhor = valor > melhor ? valor : melhor;
          alfa = alfa > melhor ? alfa : melhor;
          if (beta <= alfa) break;
        }
      }
      return melhor;
    } else {
      int melhor = 999;
      for (int i = 0; i < 9; i++) {
        if (tab[i] == null) {
          tab[i] = true;
          int valor = _minimax(tab, profundidade + 1, true, alfa, beta);
          tab[i] = null;
          melhor = valor < melhor ? valor : melhor;
          beta = beta < melhor ? beta : melhor;
          if (beta <= alfa) break;
        }
      }
      return melhor;
    }
  }

  int _melhorJogadaMinimax() {
    int melhorValor = -999;
    int melhorMovimento = -1;
    for (int i = 0; i < 9; i++) {
      if (_tabuleiro[i] == null) {
        _tabuleiro[i] = false;
        int valor = _minimax(_tabuleiro, 0, false, -999, 999);
        _tabuleiro[i] = null;
        if (valor > melhorValor) {
          melhorValor = valor;
          melhorMovimento = i;
        }
      }
    }
    return melhorMovimento;
  }



  void _checarFimOnline(Map<String, dynamic> data) {
    final winner = data['winner'] as String?;
    if (winner != null) {
      _vencedorOnline = winner;
      _jogoOnlineAtivo = false;
      setState(() {});
    }
  }

  // ==================== WIDGETS ====================

  String _labelCelula(int indice, {bool online = false}) {
    final valor = online ? _tabuleiroOnline[indice] : _tabuleiro[indice];
    if (valor == null) {
      return 'Celula ${indice + 1}';
    } else {
      return 'Celula ${indice + 1}, $valor';
    }
  }

  Widget _celularLocal(int indice) {
    final valor = _tabuleiro[indice];
    final selecionado = _vencedor != null &&
        _linhasVencedoras.any((l) => l.contains(indice) &&
            l.every((i) => _tabuleiro[i] == valor));

    return Semantics(
      label: _labelCelula(indice),
      button: true,
      child: GestureDetector(
        onTap: () => _jogarLocal(indice),
        child: Container(
          decoration: BoxDecoration(
            color: selecionado ? Colors.black : Colors.white,
            border: Border.all(color: Colors.black, width: 4),
          ),
          child: Center(
            child: Text(
              valor == null ? '' : (valor ? 'X' : 'O'),
              style: TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.bold,
                color: valor == null
                    ? Colors.black54
                    : (valor ? const Color(0xFF6D28D9) : const Color(0xFFDC2626)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _celularOnline(int indice) {
    final valor = _tabuleiroOnline[indice];
    final podeJogar = _jogoOnlineAtivo &&
        valor == null &&
        _meuSimbolo != null &&
        _vezOnline &&
        _gameId != null;
    print('CLIENTE: clique celula $indice - ativo=$_jogoOnlineAtivo, valor=$valor, meuSimbolo=$_meuSimbolo, vezOnline=$_vezOnline, gameId=$_gameId, podeJogar=$podeJogar');

    if (!podeJogar && valor == null) {
      String motivo;
      if (!_jogoOnlineAtivo) motivo = 'Jogo não está ativo';
      else if (_meuSimbolo == null) motivo = 'Seu símbolo não foi definido';
      else if (!_vezOnline) motivo = 'Não é a sua vez';
      else if (_gameId == null) motivo = 'Partida não iniciada';
      else motivo = 'Não é possível jogar';
      _exibirMotivoNaoPodeJogar(motivo);
    }

    return Semantics(
      label: _labelCelula(indice, online: true),
      button: true,
      child: GestureDetector(
        onTap: podeJogar ? () => _jogarOnline(indice) : null,
        child: Container(
          decoration: BoxDecoration(
            color: podeJogar ? Colors.black12 : Colors.white,
            border: Border.all(color: Colors.black, width: 4),
          ),
          child: Center(
            child: Text(
              valor == null ? '' : valor,
              style: TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.bold,
                color: valor == null
                    ? Colors.black54
                    : (valor == 'X' ? const Color(0xFF6D28D9) : const Color(0xFFDC2626)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _jogarOnline(int indice) {
    print('CLIENTE: _jogarOnline chamado - indice=$indice, gameId=$_gameId, meuSimbolo=$_meuSimbolo, conectado=$_conectado');
    if (_gameId == null || _meuSimbolo == null) {
      print('CLIENTE: _jogarOnline abortado - gameId ou meuSimbolo null');
      return;
    }
    print('CLIENTE: _jogarOnline - enviando mensagem move para o servidor');
    _enviarWs({
      'type': 'move',
      'gameId': _gameId,
      'position': indice,
      'player': _meuSimbolo,
    });
    print('CLIENTE: _jogarOnline - mensagem move enviada com sucesso');
  }

  void _exibirMotivoNaoPodeJogar(String motivo) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Não foi possível jogar: $motivo'),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _convidarUsuario(String nomeAlvo) {
    _enviarWs({'type': 'invite', 'target': nomeAlvo});
  }

  // ==================== BUILD ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Jogo da Velha'),
        centerTitle: true,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.settings),
            tooltip: 'Configurações',
            onSelected: (valor) {
              if (valor == 'atualizar') {
                UpdateService.checkForUpdates(context: context, showUpToDate: true);
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem<String>(
                value: 'atualizar',
                child: ListTile(
                  leading: Icon(Icons.system_update),
                  title: Text('Atualizar aplicativo'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: _mostrandoLogin
          ? _telaLogin()
          : _mostrandoLobby
              ? _telaLobby()
              : _modo == _ModoJogo.online
                  ? _telaJogoOnline()
                  : _modo == _ModoJogo.localPvP || _modo == _ModoJogo.localCpu
                      ? _telaJogoLocal()
                      : _telaPrincipal(),
    );
  }

  Widget _telaPrincipal() {
    return Column(
      children: [
        // Status / conexão
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          color: const Color(0xFF6D28D9).withValues(alpha: 0.1),
          child: Center(
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _conectado ? Icons.wifi : Icons.wifi_off,
                      color: _conectado ? Colors.green : Colors.red,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _conectado
                          ? 'Conectado ao servidor'
                          : (_conectando ? 'Conectando...' : 'Desconectado'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
                if (_erroWs.isNotEmpty)
                  Text(
                    _erroWs,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                if (_msgStatus.isNotEmpty)
                  Text(
                    _msgStatus,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
              ],
            ),
          ),
        ),

        // Tela de modo
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Escolha o modo de jogo',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton.icon(
                    onPressed: () => setState(() {
                      _modo = _ModoJogo.localPvP;
                      _nomeJogadorLocal = _userName ?? 'Jogador';
                    }),
                    icon: const Icon(Icons.people),
                    label: const Text('2 jogadores (mesmo aparelho)'),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton.icon(
                    onPressed: _mostrarSelecaoDificuldade,
                    icon: const Icon(Icons.computer),
                    label: const Text('Contra o computador'),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (_userName != null) {
                        // Já está logado: vai direto para o lobby
                        setState(() {
                          _mostrandoLogin = false;
                          _mostrandoLobby = true;
                          _msgStatus = 'Lobby — usuários online';
                        });
                        _enviarWs({'type': 'get_online'});
                        return;
                      }
                      if (!_conectado && !_conectando) {
                        setState(() {
                          _msgStatus = 'Conectando ao servidor...';
                        });
                        _conectarWebSocket();
                      }
                      // Usuário não logado: abre tela de login
                      setState(() => _mostrandoLogin = true);
                    },
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Jogar online (precisa de conta)'),
                  ),
                ),
                const SizedBox(height: 24),
                if (_userName != null)
                  TextButton.icon(
                    onPressed: _sairDoJogoOnline,
                    icon: const Icon(Icons.logout),
                    label: Text('Sair da conta ($_userName)'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------- Tela login / registro ----------
  Widget _telaLogin() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          color: const Color(0xFF6D28D9).withValues(alpha: 0.1),
          child: Center(
            child: Text(
              _msgStatus.isNotEmpty ? _msgStatus : 'Entrar ou criar conta',
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Jogo da Velha Online',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text('Entre ou crie sua conta para jogar contra outras pessoas'),
                const SizedBox(height: 24),
                TextField(
                  controller: _loginNomeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome de usuário',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _loginSenhaCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Senha',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _loginEmailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Gmail para recuperar a senha (opcional, só no cadastro)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () => _fazerLogin(false),
                    icon: const Icon(Icons.login),
                    label: const Text('Entrar'),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: () => _fazerLogin(true),
                    icon: const Icon(Icons.person_add),
                    label: const Text('Criar conta'),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: _dialogoEsqueciSenha,
                  icon: const Icon(Icons.lock_reset),
                  label: const Text('Esqueci minha senha'),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: () => setState(() => _mostrandoLogin = false),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Voltar'),
                ),
                if (_erroWs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(_erroWs, style: const TextStyle(color: Colors.red)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------- Tela lobby ----------
  Widget _telaLobby() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 8),
          color: const Color(0xFF6D28D9).withValues(alpha: 0.1),
          child: Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text('Usuário: ',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text(_userName ?? ''),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inviteNomeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nome do usuário para convidar',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: _inviteNomeCtrl.text.isEmpty || !_conectado
                          ? null
                          : () => _convidarUsuario(_inviteNomeCtrl.text.trim()),
                      icon: const Icon(Icons.send),
                      label: const Text('Convidar'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: _usuariosOnline.isEmpty
                      ? const Center(
                          child: Text('Nenhum outro usuário online no momento.'))
                      : ListView.builder(
                          itemCount: _usuariosOnline.length,
                          itemBuilder: (_, i) {
                            final u = _usuariosOnline[i];
                            final nome = u['name'] ?? '';
                            final status = u['status'] ?? '';
                            final ehEu = nome == _userName;
                            return ListTile(
                              leading: CircleAvatar(
                                child: Text(ehEu ? 'EU' : nome.isNotEmpty ? nome[0].toUpperCase() : '?'),
                              ),
                              title: Text(nome),
                              subtitle: Text(status),
                              trailing: ehEu || !_conectado
                                  ? null
                                  : ElevatedButton(
                                      onPressed: () => _convidarUsuario(nome),
                                      child: const Text('Convidar'),
                                    ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _enviarWs({'type': 'get_online'}),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Atualizar lista'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _mostrandoLobby = false),
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Voltar ao menu'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _dialogoEmailRecuperacao,
                        icon: const Icon(Icons.mark_email_read),
                        label: Text(_temEmailRecuperacao
                            ? 'Gmail de recuperação'
                            : 'Cadastrar Gmail de recuperação'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _dialogoApagarConta,
                        icon: const Icon(Icons.delete_forever),
                        label: const Text('Apagar minha conta'),
                        style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.red),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------- Tela jogo online ----------
  Widget _telaJogoOnline() {
    return Column(
      children: [
        // Placar online
        Expanded(
          flex: 1,
          child: Card(
            margin: const EdgeInsets.all(16),
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _placarItemOnline('Você', _meuSimbolo ?? '?',
                      _meuSimbolo == 'X' ? const Color(0xFF6D28D9) : Colors.grey),
                  _placarItemOnline('Oponente', _oponente ?? '?',
                      _oponente == 'X' ? const Color(0xFF6D28D9) : const Color(0xFFDC2626)),
                  if (_vencedorOnline != null)
                    Text(_vencedorOnline == 'draw'
                        ? 'Empate'
                        : 'Vencedor: $_vencedorOnline',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            ),
          ),
        ),

        // Tabuleiro online
        Expanded(
          flex: 2,
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: GridView.builder(
                padding: const EdgeInsets.all(24),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 1,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: 9,
                itemBuilder: (_, i) => _celularOnline(i),
              ),
            ),
          ),
        ),

        // Status vez
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 16),
          color: const Color(0xFF6D28D9).withValues(alpha: 0.08),
          child: Center(
            child: Text(
              !_jogoOnlineAtivo
                  ? (_vencedorOnline == null
                      ? 'Empate!'
                      : 'Jogador $_vencedorOnline venceu!')
                  : _vezOnline
                      ? 'Sua vez ($_meuSimbolo)'
                      : 'Vez do oponente ($_oponente)',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
        ),

        // Botões
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _gameId != null ? _sairDoJogoOnline : null,
                      icon: const Icon(Icons.logout),
                      label: const Text('Sair da partida'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _reiniciarOnline(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Nova partida'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  onPressed: _voltarAoMenuPrincipal,
                  icon: const Icon(Icons.menu),
                  label: const Text('Voltar ao menu principal'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _reiniciarOnline() {
    if (_gameId == null) return;
    setState(() {
      _tabuleiroOnline.fillRange(0, 9, null);
      _vezOnline = _meuSimbolo == 'X';
      _jogoOnlineAtivo = true;
      _vencedorOnline = null;
    });
  }

  Widget _placarItemOnline(String label, String valor, Color cor) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 14, color: cor)),
        Text(valor, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      ],
    );
  }

  // ---------- Tela jogo local ----------
  Widget _telaJogoLocal() {
    return Column(
      children: [
        // Anuncio de voz para TalkBack (anuncia jogadas e resultados)
        Semantics(
          label: _textoAnuncio,
          textDirection: TextDirection.ltr,
          child: const SizedBox.shrink(),
        ),

        // Placar
        Expanded(
          flex: 1,
          child: Card(
            margin: const EdgeInsets.all(16),
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _placarItem('X', _placarX, const Color(0xFF6D28D9)),
                  _placarItem('Empates', _empates, Colors.grey),
                  _placarItem('O', _placarO, const Color(0xFFDC2626)),
                ],
              ),
            ),
          ),
        ),

        // Tabuleiro
        Expanded(
          flex: 2,
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: GridView.builder(
                padding: const EdgeInsets.all(24),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  childAspectRatio: 1,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: 9,
                itemBuilder: (_, i) => _celularLocal(i),
              ),
            ),
          ),
        ),

        // Status / vez
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 16),
          color: const Color(0xFF6D28D9).withValues(alpha: 0.08),
          child: Center(
            child: Text(
              !_jogoAtivo
                  ? (_vencedor == 'draw'
                      ? 'Empate!'
                      : '$_nomeJogadorLocal venceu!')
                  : 'Vez do jogador $_nomeJogadorLocal',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF6D28D9),
              ),
            ),
          ),
        ),

        // Botão reiniciar
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: _reiniciarLocal,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Jogar novamente'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6D28D9),
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton.icon(
                  onPressed: _voltarAoMenuPrincipal,
                  icon: const Icon(Icons.menu),
                  label: const Text('Voltar ao menu principal'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _placarItem(String label, int valor, Color cor) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 14, color: cor)),
        Text('$valor', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
