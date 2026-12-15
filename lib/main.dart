import 'package:material_ui/material_ui.dart';
import 'update_service.dart';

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

class _JogoDaVelhaPageState extends State<JogoDaVelhaPage> {
  // 9 casas do tabuleiro: null = vazia, true = X, false = O
  final List<bool?> _tabuleiro = List.filled(9, null);
  bool _vezX = true; // X começa
  int _placarX = 0;
  int _placarO = 0;
  int _empates = 0;
  bool _jogoAtivo = true;
  String? _vencedor;

  // Linhas vencedoras (índices das casas)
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

  void _jogar(int indice) {
    if (!_jogoAtivo || _tabuleiro[indice] != null) return;

    setState(() {
      _tabuleiro[indice] = _vezX;
      _vezX = !_vezX;
      _checarResultado();
    });
  }

  void _checarResultado() {
    for (final linha in _linhasVencedoras) {
      final a = _tabuleiro[linha[0]];
      final b = _tabuleiro[linha[1]];
      final c = _tabuleiro[linha[2]];
      if (a != null && a == b && b == c) {
        _finalizarJogo(vencedor: a == true ? 'X' : 'O');
        return;
      }
    }

    if (!_tabuleiro.contains(null)) {
      _finalizarJogo(empate: true);
    }
  }

  void _finalizarJogo({String? vencedor, bool empate = false}) {
    _jogoAtivo = false;
    _vencedor = vencedor;

    if (empate) {
      _empates++;
    } else if (vencedor == 'X') {
      _placarX++;
    } else if (vencedor == 'O') {
      _placarO++;
    }
  }

  void _reiniciar() {
    setState(() {
      for (int i = 0; i < _tabuleiro.length; i++) {
        _tabuleiro[i] = null;
      }
      _vezX = true;
      _jogoAtivo = true;
      _vencedor = null;
    });
  }

  Widget _celular(int indice) {
    final valor = _tabuleiro[indice];
    final selecionado = _vencedor != null &&
        _linhasVencedoras.any((l) => l.contains(indice) &&
            l.every((i) => _tabuleiro[i] == valor));

    // Acessibilidade: anuncia o número da célula (1–9) para leitores de tela
    final String label;
    if (valor == null) {
      label = 'Celula ${indice + 1}';
    } else {
      label = 'Celula ${indice + 1}, ${valor ? 'X' : 'O'}';
    }

    return Semantics(
      label: label,
      button: true,
      child: GestureDetector(
        onTap: () => _jogar(indice),
      child: Container(
        decoration: BoxDecoration(
          color: selecionado ? const Color(0xFFFBBF24) : null,
          border: Border.all(color: Colors.grey.shade300, width: 1),
        ),
        child: Center(
          child: Text(
            valor == null ? '' : (valor ? 'X' : 'O'),
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.bold,
              color: valor == null
                  ? Colors.grey.shade400
                  : (valor ? const Color(0xFF6D28D9) : const Color(0xFFDC2626)),
            ),
          ),
        ),
      ),
    ),
  );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Jogo da Velha'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.cloud_download),
            tooltip: 'Verificar atualização',
            onPressed: () => UpdateService.checkForUpdates(
              context: context,
              showUpToDate: true,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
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
                  itemBuilder: (_, i) => _celular(i),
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
                    ? (_vencedor == null
                        ? 'Empate!'
                        : 'Jogador $_vencedor venceu!')
                    : 'Vez do jogador ${_vezX ? 'X' : 'O'}',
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
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _reiniciar,
                icon: const Icon(Icons.refresh),
                label: const Text('Jogar novamente'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6D28D9),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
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
