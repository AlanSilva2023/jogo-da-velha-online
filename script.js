(() => {
  try {
    console.log("Script do jogo da velha carregado");
    debugWS("Script carregado, conectando...");

    // Handler global de erro para capturar e exibir no debug-ws
    window.onerror = function (msg, url, line, col, error) {
      const debug = document.getElementById('debug-ws');
      if (debug) {
        debug.textContent = "ERRO JS: " + msg + " (linha " + line + ":" + col + ")";
        if (error && error.stack) {
          debug.textContent += "\n" + error.stack.substring(0, 500);
        }
      }
      console.error("ERRO JS capturado:", msg, error);
      return true;
    };

  // ==================== CONFIGURAÇÃO ====================
  // Detecta se a página está em HTTPS para usar WebSocket seguro (wss://)
  const isHttps = window.location.protocol === 'https:';
  const WS_URL = isHttps
    ? 'wss://162.35.27.25/ws'
    : 'ws://162.35.27.25:4041/ws';

  const WINNING_LINES = [
    [0, 1, 2], [3, 4, 5], [6, 7, 8],
    [0, 3, 6], [1, 4, 7], [2, 5, 8],
    [0, 4, 8], [2, 4, 6],
  ];

  // ==================== ESTADO ====================
  let socket = null;
  let userId = null;
  let userName = null;
  let currentGameId = null;
  let mySymbol = null;           // 'X' ou 'O' na partida online

  // Jogo local
  let gameMode = null;           // 'online' | 'local-pvp' | 'local-cpu'
  let cpuDifficulty = 'medio';   // 'facil' | 'medio' | 'dificil'
  let board = Array(9).fill("");
  let gameOver = false;
  let currentPlayer = 'X';       // 'X' começa
  let winningLine = [];

  let soundEnabled = true;
  let vibrationEnabled = true;
  let highContrastEnabled = false;

  // Convite pendente recebido (online)
  let pendingInvite = null;

  // Contexto de áudio (Web Audio API)
  let audioCtx = null;

  // ==================== DOM ====================
  const telaModo = document.getElementById("tela-modo");
  const telaLogin = document.getElementById("tela-login");
  const telaLobby = document.getElementById("tela-lobby");
  const telaJogo = document.getElementById("tela-jogo");

  const btnModoLocal = document.getElementById("btn-modo-local");
  const btnModoCpu = document.getElementById("btn-modo-cpu");
  const btnModoOnline = document.getElementById("btn-modo-online");
  const btnVoltarModo = document.getElementById("btn-voltar-modo");

  const loginNome = document.getElementById("login-nome");
  const loginSenha = document.getElementById("login-senha");
  const btnLogin = document.getElementById("btn-login");
  const btnRegister = document.getElementById("btn-register");
  const loginMsg = document.getElementById("login-msg");

  const lobbyNome = document.getElementById("lobby-nome");
  const lobbyStatus = document.getElementById("lobby-status");
  const btnLogout = document.getElementById("btn-logout");
  const listaOnline = document.getElementById("lista-online");

  const tituloJogo = document.getElementById("titulo-jogo");
  const statusJogo = document.getElementById("status-jogo");
  const btnSairPartida = document.getElementById("btn-voltar-modo");
  const btnLerTabuleiro = document.getElementById("btn-ler-tabuleiro");
  const btnNovaPartidaLocal = document.getElementById("btn-nova-partida-local");
  const btnJogarNovamente = document.getElementById("btn-jogar-novamente");
  const btnVoltarModoModal = document.getElementById("btn-voltar-modo-modal");
  const modalFim = document.getElementById("modal-fim");
  const modalFimMensagem = document.getElementById("modal-fim-mensagem");

  const cells = Array.from(document.querySelectorAll(".cell"));
  const tabuleiro = document.getElementById("tabuleiro");

  const urgentAnnouncer = document.getElementById("anunciador-urgente");
  const politeAnnouncer = document.getElementById("anunciador-educado");

  // Helper seguro para addEventListener: evita erro "Cannot read properties of null"
  function safeAddListener(el, event, callback) {
    if (el && typeof el.addEventListener === "function") {
      el.addEventListener(event, callback);
    } else {
      console.warn("Elemento não encontrado para addEventListener:", event);
    }
  }

  // ==================== ÁUDIO / VIBRAÇÃO ====================
  function announce(message, priority = "assertive") {
    const target = priority === "assertive" ? urgentAnnouncer : politeAnnouncer;
    target.textContent = "";
    window.setTimeout(() => {
      target.textContent = message;
    }, 50);
  }

  function playTone(freq, duration = 0.12, type = "sine", delay = 0) {
    if (!soundEnabled) return;
    try {
      if (!audioCtx) {
        const AudioContextClass = window.AudioContext || window.webkitAudioContext;
        if (!AudioContextClass) return;
        audioCtx = new AudioContextClass();
      }
      if (audioCtx.state === "suspended") audioCtx.resume();
      const now = audioCtx.currentTime + delay;
      const osc = audioCtx.createOscillator();
      const gain = audioCtx.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(freq, now);
      gain.gain.setValueAtTime(0.15, now);
      gain.gain.exponentialRampToValueAtTime(0.001, now + duration);
      osc.connect(gain);
      gain.connect(audioCtx.destination);
      osc.start(now);
      osc.stop(now + duration);
    } catch {}
  }

  function playSoundEffect(kind) {
    if (kind === "X") playTone(523.25, 0.12, "sine");
    else if (kind === "O") playTone(392.0, 0.12, "triangle");
    else if (kind === "error") playTone(180, 0.18, "sawtooth");
    else if (kind === "win") {
      playTone(523.25, 0.12, "sine", 0);
      playTone(659.25, 0.12, "sine", 0.13);
      playTone(783.99, 0.25, "sine", 0.26);
    } else if (kind === "draw") {
      playTone(330, 0.15, "sine", 0);
      playTone(293.66, 0.2, "sine", 0.16);
    } else if (kind === "invite") playTone(700, 0.1, "sine", 0);
  }

  function vibrate(pattern) {
    if (!vibrationEnabled || !navigator.vibrate) return;
    try { navigator.vibrate(pattern); } catch {}
  }

  // ==================== TELA ====================
  function showScreen(id) {
    document.querySelectorAll(".screen").forEach((s) => s.classList.remove("active"));
    const el = document.getElementById(id);
    if (el) el.classList.add("active");
  }

  function setStatus(el, text) {
    if (el) el.textContent = text;
  }

  // ==================== JOGO LOCAL ====================
  function iniciarJogoLocal(modo, dificuldade = 'medio') {
    gameMode = modo;
    cpuDifficulty = dificuldade;
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    currentGameId = null;
    mySymbol = null;

    // Remove classes de modo anterior e adiciona modo-jogo
    document.body.classList.remove('modo-cpu', 'modo-jogo');
    document.body.classList.add('modo-jogo');

    showScreen("tela-jogo");

    if (modo === 'local-pvp') {
      // Adiciona classe para tabuleiro na parte superior
      document.body.classList.add('modo-cpu');
      tituloJogo.textContent = "2 Jogadores";
      setStatus(statusJogo, "Vez do jogador X");
      announce("Jogo local iniciado. Jogador X começa.");
    } else if (modo === 'local-cpu') {
      // Adiciona classe para tabuleiro na parte superior
      document.body.classList.add('modo-cpu');
      tituloJogo.textContent = "Contra o Computador";
      setStatus(statusJogo, "Sua vez (você é X)");
      announce("Jogo contra o computador. Você é X e começa.");
    }

    updateBoardUI();

    // Se for CPU e CPU começa (O), faz a jogada inicial
    if (modo === 'local-cpu' && currentPlayer === 'O') {
      setTimeout(() => jogadaCPU(), 600);
    }
  }

  safeAddListener(btnModoLocal, "click", () => iniciarJogoLocal('local-pvp'));
  safeAddListener(btnModoCpu, "click", () => iniciarJogoLocal('local-cpu', cpuDifficulty));
  safeAddListener(btnModoOnline, "click", () => {
    showScreen("tela-login");
  });

  safeAddListener(btnVoltarModo, "click", () => {
    if (gameMode === 'online' && currentGameId && socket) {
      if (confirm("Sair da partida online?")) {
        send({ type: "leave" });
      } else {
        return;
      }
    }
    gameMode = null;
    currentGameId = null;
    mySymbol = null;
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    showScreen("tela-modo");
  });

  safeAddListener(btnNovaPartidaLocal, "click", () => {
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    updateBoardUI();
    if (gameMode === 'local-pvp') {
      setStatus(statusJogo, "Vez do jogador X");
      announce("Nova partida. Jogador X começa.");
    } else if (gameMode === 'local-cpu') {
      setStatus(statusJogo, "Sua vez (você é X)");
      announce("Nova partida. Você é X e começa.");
    }
    if (gameMode === 'local-cpu' && currentPlayer === 'O') {
      setTimeout(() => jogadaCPU(), 600);
    }
  });

  // ==================== IA (MINIMAX) ====================
  function getAvailableMoves(b) {
    return b.map((v, i) => v === "" ? i : null).filter(v => v !== null);
  }

  function minimax(b, depth, isMaximizing, alpha, beta, cpuSymbol) {
    const humanSymbol = cpuSymbol === 'X' ? 'O' : 'X';
    const result = checkWinner(b);
    if (result) {
      if (result.winner === cpuSymbol) return 10 - depth;
      if (result.winner === humanSymbol) return depth - 10;
      return 0;
    }

    const moves = getAvailableMoves(b);
    if (moves.length === 0) return 0;

    if (isMaximizing) {
      let bestScore = -Infinity;
      for (const move of moves) {
        b[move] = cpuSymbol;
        const score = minimax(b, depth + 1, false, alpha, beta, cpuSymbol);
        b[move] = "";
        bestScore = Math.max(bestScore, score);
        alpha = Math.max(alpha, score);
        if (beta <= alpha) break;
      }
      return bestScore;
    } else {
      let bestScore = Infinity;
      for (const move of moves) {
        b[move] = humanSymbol;
        const score = minimax(b, depth + 1, true, alpha, beta, cpuSymbol);
        b[move] = "";
        bestScore = Math.min(bestScore, score);
        beta = Math.min(beta, score);
        if (beta <= alpha) break;
      }
      return bestScore;
    }
  }

  function jogadaCPU() {
    if (gameOver || gameMode !== 'local-cpu' || currentPlayer !== 'O') return;

    const cpuSymbol = 'O';
    const moves = getAvailableMoves(board);
    if (moves.length === 0) return;

    let chosenMove;

    if (cpuDifficulty === 'facil') {
      // Escolhe aleatório
      chosenMove = moves[Math.floor(Math.random() * moves.length)];
    } else if (cpuDifficulty === 'medio') {
      // 50% chance de jogar aleatório, 50% minimax
      if (Math.random() < 0.5) {
        chosenMove = moves[Math.floor(Math.random() * moves.length)];
      } else {
        chosenMove = melhorJogadaMinimax(cpuSymbol);
      }
    } else {
      // difÍcil: sempre minimax
      chosenMove = melhorJogadaMinimax(cpuSymbol);
    }

    if (chosenMove !== null && chosenMove !== undefined) {
      handleCellClickLocal(chosenMove);
    }
  }

  function melhorJogadaMinimax(cpuSymbol) {
    const moves = getAvailableMoves(board);
    let bestScore = -Infinity;
    let bestMove = moves[0];

    for (const move of moves) {
      board[move] = cpuSymbol;
      const score = minimax(board, 0, false, -Infinity, Infinity, cpuSymbol);
      board[move] = "";
      if (score > bestScore) {
        bestScore = score;
        bestMove = move;
      }
    }
    return bestMove;
  }

  // ==================== WEBSOCKET (ONLINE) ====================
  // Debug: mostrar estado do WebSocket no DOM
  function debugWS(msg) {
    const el = document.getElementById('debug-ws');
    if (el) el.textContent = msg;
    console.log('WS:', msg);
  }

  let pingInterval = null;
  let reconnectAttempts = 0;
  const maxReconnectAttempts = 10;
  let isReconnecting = false;

  function connect() {
    debugWS("Iniciando conexão WebSocket para: " + WS_URL);
    console.log("Conectando WebSocket para:", WS_URL);
    socket = new WebSocket(WS_URL);

    socket.onopen = () => {
      console.log("WebSocket conectado");
      debugWS("WebSocket conectado");
      reconnectAttempts = 0;
      isReconnecting = false;
      setStatus(lobbyStatus, "Conectado ao servidor");
      startPingInterval();
      while (sendQueue.length > 0) {
        const pending = sendQueue.shift();
        socket.send(JSON.stringify(pending));
      }
    };

    socket.onclose = () => {
      console.log("WebSocket desconectado");
      debugWS("WebSocket desconectado");
      stopPingInterval();
      setStatus(lobbyStatus, "Desconectado do servidor");
      announce("Conexão com o servidor perdida.");
      attemptReconnect();
    };

    socket.onerror = (e) => {
      console.error("Erro WebSocket:", e);
      debugWS("Erro WebSocket");
      setStatus(lobbyStatus, "Erro de conexão");
    };

    socket.onmessage = (event) => {
      let data;
      try { data = JSON.parse(event.data); } catch { return; }
      handleMessage(data);
    };
  }

  function startPingInterval() {
    stopPingInterval();
    pingInterval = setInterval(() => {
      if (socket && socket.readyState === WebSocket.OPEN) {
        socket.send(JSON.stringify({ type: "ping" }));
      }
    }, 30000);
  }

  function stopPingInterval() {
    if (pingInterval) {
      clearInterval(pingInterval);
      pingInterval = null;
    }
  }

  function attemptReconnect() {
    if (isReconnecting || reconnectAttempts >= maxReconnectAttempts) return;
    isReconnecting = true;
    reconnectAttempts++;
    const delay = Math.min(1000 * reconnectAttempts, 10000);
    debugWS("Reconectando em " + (delay / 1000) + "s (tentativa " + reconnectAttempts + ")...");
    setTimeout(() => {
      isReconnecting = false;
      connect();
    }, delay);
  }

  let sendQueue = [];

  function send(data) {
    if (socket && socket.readyState === WebSocket.OPEN) {
      socket.send(JSON.stringify(data));
      while (sendQueue.length > 0) {
        const pending = sendQueue.shift();
        socket.send(JSON.stringify(pending));
      }
    } else {
      sendQueue.push(data);
      if (socket && socket.readyState !== WebSocket.OPEN && socket.readyState !== WebSocket.CONNECTING) {
        connect();
      }
    }
  }

  function handleMessage(data) {
    const type = data.type;

    switch (type) {
      case "pong":
        // Resposta do heartbeat - conexão está viva
        break;

      case "ok":
        loginMsg.textContent = data.message || "";
        loginMsg.style.color = "var(--primary)";
        debugWS("Resposta ok: userId=" + data.userId + ", name=" + data.name);
        // Se NÃO tem userId, é um registro bem-sucedido
        if (!data.userId) {
          loginMsg.textContent = "Conta criada com sucesso!";
          loginNome.value = "";
          loginSenha.value = "";
          announce("Conta criada com sucesso! Agora faça login.");
        } else {
          // Login bem-sucedido
          userId = data.userId;
          userName = data.name || loginNome.value.trim();
          loginNome.value = "";
          loginSenha.value = "";
          loginMsg.textContent = "";
          lobbyNome.textContent = userName;
          setStatus(lobbyStatus, "Conectado — carregando usuários...");
          showScreen("tela-lobby");
          // Solicita lista de usuários online
          send({ type: "get_online" });
          announce(`Bem-vindo, ${userName}.`);
        }
        break;

      case "error":
        loginMsg.textContent = data.message || "Erro";
        loginMsg.style.color = "var(--x-color)";
        announce("Erro: " + (data.message || ""));
        break;

      case "online":
        renderOnlineList(data.users);
        break;

      case "invite_received":
        pendingInvite = { from: data.from, gameId: data.gameId };
        playSoundEffect("invite");
        vibrate([60, 40, 60]);
        announce(`Convite recebido de ${data.from}.`);
        const aceitar = confirm(`${data.from} convida você para jogar da velha. Aceitar?`);
        send({ type: "invite_response", inviter: data.from, accept: aceitar, gameId: data.gameId });
        if (!aceitar) pendingInvite = null;
        break;

      case "invite_accepted":
        enterOnlineGame(data.gameId, data.you, data.opponent);
        break;

      case "game_start":
        enterOnlineGame(data.gameId, data.you, data.opponent);
        break;

      case "move_made":
        applyRemoteMove(data.position, data.player, data.board, data.turn, data.gameId);
        break;

      case "game_over":
        endGame(data.winner, data.winnerName, data.board, data.reason);
        break;

      case "opponent_left":
        announce("O oponente saiu da partida.");
        setStatus(statusJogo, "O oponente saiu.");
        leaveOnlineGame();
        break;

      default:
        console.log("Mensagem não tratada:", type);
    }
  }

  // ==================== LOGIN / REGISTRO ====================
  function doLogin(register, savePassword = true) {
    const nome = loginNome.value.trim();
    const senha = loginSenha.value.trim();
    if (!nome || !senha) {
      loginMsg.textContent = "Nome e senha são obrigatórios.";
      loginMsg.style.color = "var(--x-color)";
      return;
    }
    send({ type: register ? "register" : "login", name: nome, password: senha, savePassword });
  }

  safeAddListener(btnLogin, "click", () => doLogin(false));
  safeAddListener(btnRegister, "click", () => {
    const nome = loginNome.value.trim();
    const senha = loginSenha.value.trim();
    if (!nome || !senha) {
      loginMsg.textContent = "Nome e senha são obrigatórios.";
      loginMsg.style.color = "var(--x-color)";
      return;
    }
    const salvar = confirm(
      `Deseja salvar a senha do usuário "${nome}" no servidor?\n\n` +
      "• Sim: a senha será salva e você poderá fazer login em qualquer dispositivo.\n" +
      "• Não: a conta será criada, mas a senha NÃO será salva no servidor."
    );
    doLogin(true, salvar);
  });

  safeAddListener(loginSenha, "keydown", (e) => {
    if (e.key === "Enter") doLogin(false, true);
  });

  // ==================== LOBBY ====================
  function renderOnlineList(users) {
    listaOnline.innerHTML = "";
    const me = userName;
    const outros = users.filter((u) => u.name !== me);

    if (outros.length === 0) {
      listaOnline.innerHTML = '<p class="vazio">Nenhum outro usuário online no momento.</p>';
      return;
    }

    for (const u of outros) {
      const div = document.createElement("div");
      div.className = "online-user";
      div.innerHTML = `
        <span>${u.name} (${u.status})</span>
        <button type="button" class="btn btn-convidar" data-target="${u.name}">Convidar</button>
      `;
      const btnConvidar = div.querySelector(".btn-convidar");
      safeAddListener(btnConvidar, "click", () => {
        send({ type: "invite", target: u.name });
      });
      listaOnline.appendChild(div);
    }
  }

  safeAddListener(btnLogout, "click", () => {
    if (socket) socket.close();
    userId = null;
    userName = null;
    currentGameId = null;
    mySymbol = null;
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    showScreen("tela-modo");
    loginNome.value = "";
    loginSenha.value = "";
    loginMsg.textContent = "";
  });

  // ==================== PARTIDA ONLINE ====================
  function enterOnlineGame(gameId, symbol, opponent) {
    gameMode = 'online';
    currentGameId = gameId;
    mySymbol = symbol;
    board = Array(9).fill("");
    gameOver = false;
    winningLine = [];
    currentPlayer = 'X';

    // Adiciona classe para tabuleiro na parte superior
    document.body.classList.add('modo-jogo');

    showScreen("tela-jogo");
    tituloJogo.textContent = `Online vs ${opponent}`;
    setStatus(statusJogo, mySymbol === "X" ? "Sua vez" : `Aguardando ${opponent}`);
    announce(`Partida online iniciada. Você é ${mySymbol}. Oponente: ${opponent}.`);
    updateBoardUI();
  }

  function applyRemoteMove(position, player, boardState, turn, gameId) {
    if (gameId !== currentGameId) return;
    board = boardState.slice();
    gameOver = boardState.every((c) => c !== "") || checkWinner(board) !== null;
    updateBoardUI();

    const row = Math.floor(position / 3) + 1;
    const col = (position % 3) + 1;
    announce(`${player} marcou na linha ${row}, coluna ${col}.`);

    if (gameOver) {
      const result = checkWinner(board);
      endGame(result ? result.winner : "draw", null, board);
      return;
    }

    const minhaVez = turn === mySymbol;
    setStatus(statusJogo, minhaVez ? "Sua vez de jogar." : `Vez do oponente (${turn}).`);
    announce(minhaVez ? "Sua vez de jogar." : `Vez do oponente.`);
  }

  function endGame(winner, winnerName, boardState, reason) {
    board = boardState.slice();
    gameOver = true;
    winningLine = [];
    updateBoardUI();

    // Se for modo local, exibe o modal de fim de partida
    if (gameMode === 'local-pvp' || gameMode === 'local-cpu') {
      let mensagem = '';
      if (winner === 'draw') {
        mensagem = 'Empate! Ninguém venceu.';
      } else {
        const nomeVencedor = winner === 'X' ? 'Jogador X' : 'Jogador O';
        mensagem = nomeVencedor + ' venceu!';
      }
      modalFimMensagem.textContent = mensagem;
      modalFim.style.display = 'flex';
      announce(mensagem);
      playSoundEffect(winner === 'draw' ? 'draw' : 'win');
      vibrate(winner === 'draw' ? [60, 40, 60] : [80, 50, 80, 50, 140]);
      return;
    }

    // Modo online - comportamento existente
    if (winner === "draw") {
      setStatus(statusJogo, "Empate! Ninguém venceu.");
      announce("Empate! Ninguém venceu esta partida.");
      playSoundEffect("draw");
      vibrate([60, 40, 60]);
    } else {
      const meWon = winner === mySymbol;
      setStatus(statusJogo, meWon ? "Você venceu!" : "Você perdeu.");
      announce(meWon ? "Parabéns, você venceu!" : "Você perdeu esta partida.");
      playSoundEffect(meWon ? "win" : "error");
      vibrate(meWon ? [80, 50, 80, 50, 140] : [40, 40, 40]);
    }

    currentGameId = null;
    mySymbol = null;
  }

  function leaveOnlineGame() {
    if (currentGameId && socket) {
      send({ type: "leave" });
    }
    document.body.classList.remove('modo-jogo');
    currentGameId = null;
    mySymbol = null;
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    showScreen("tela-lobby");
  }

  safeAddListener(btnSairPartida, "click", () => {
    if (gameMode === 'online') {
      if (currentGameId) {
        if (confirm("Sair da partida atual?")) leaveOnlineGame();
      } else {
        leaveOnlineGame();
      }
    } else {
      document.body.classList.remove('modo-jogo');
      showScreen("tela-modo");
    }
  });

  // ==================== MODAL DE FIM DE PARTIDA ====================
  safeAddListener(btnJogarNovamente, "click", () => {
    modalFim.style.display = "none";
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    updateBoardUI();
    if (gameMode === 'local-pvp') {
      setStatus(statusJogo, "Vez do jogador X");
      announce("Nova partida. Jogador X começa.");
    } else if (gameMode === 'local-cpu') {
      setStatus(statusJogo, "Sua vez (você é X)");
      announce("Nova partida. Você é X e começa.");
      if (currentPlayer === 'O') {
        setTimeout(() => jogadaCPU(), 600);
      }
    }
  });

  safeAddListener(btnVoltarModoModal, "click", () => {
    modalFim.style.display = "none";
    document.body.classList.remove('modo-jogo');
    gameMode = null;
    currentGameId = null;
    mySymbol = null;
    board = Array(9).fill("");
    gameOver = false;
    currentPlayer = 'X';
    winningLine = [];
    showScreen("tela-modo");
  });

  // ==================== TABULEIRO ====================
  function getCellLabel(index) {
    const row = Math.floor(index / 3) + 1;
    const col = (index % 3) + 1;
    const value = board[index];
    let stateText = "vazio";
    if (value === "X" || value === "O") stateText = `marcado com ${value}`;
    if (winningLine.includes(index)) stateText += ", faz parte da linha vencedora";
    return `Linha ${row}, coluna ${col}, ${stateText}`;
  }

  function updateBoardUI() {
    cells.forEach((cell, index) => {
      const value = board[index];
      cell.textContent = value;
      cell.setAttribute("aria-label", getCellLabel(index));
      const disabled = value !== "" || gameOver;
      cell.setAttribute("aria-disabled", disabled ? "true" : "false");
      cell.classList.toggle("mark-x", value === "X");
      cell.classList.toggle("mark-o", value === "O");
      cell.classList.toggle("winning-cell", winningLine.includes(index));
    });

    // Roving tabindex: apenas uma célula vazia/interativa fica no tab order (WAI-ARIA grid)
    const active = document.activeElement;
    let activeIndex = null;
    if (cells.includes(active)) {
      const idx = Number(active.dataset.index);
      if (board[idx] === "" && !gameOver) {
        activeIndex = idx;
      }
    }
    if (activeIndex === null) {
      const primeiraVazia = document.querySelector('.cell:not([aria-disabled="true"])');
      if (primeiraVazia) activeIndex = Number(primeiraVazia.dataset.index);
      else activeIndex = 0;
    }
    setRovingTabindex(activeIndex);

    // Foco automático na primeira célula vazia quando nenhuma célula está focada
    if (!cells.includes(document.activeElement)) {
      const alvo = cells[activeIndex];
      if (alvo) {
        alvo.focus();
        alvo.scrollIntoView({ behavior: "instant", block: "center" });
      }
    }
  }

  function setRovingTabindex(indexAtivo) {
    cells.forEach((cell, index) => {
      cell.tabIndex = index === indexAtivo ? 0 : -1;
    });
  }

  function checkWinner(b) {
    for (const line of WINNING_LINES) {
      const [a, b2, c] = line;
      if (b[a] && b[a] === b[b2] && b[a] === b[c]) return { winner: b[a], line };
    }
    if (b.every((cell) => cell !== "")) return { winner: "draw", line: [] };
    return null;
  }

  function handleCellClick(index) {
    if (gameOver) {
      playSoundEffect("error");
      announce("A partida já terminou.");
      return;
    }
    if (board[index] !== "") {
      playSoundEffect("error");
      announce("Esta casa já está ocupada.");
      return;
    }

    if (gameMode === 'online') {
      if (!currentGameId || !mySymbol) {
        announce("Não há partida ativa.");
        return;
      }
      send({ type: "move", gameId: currentGameId, position: index, player: mySymbol });
    } else {
      handleCellClickLocal(index);
    }
  }

  function handleCellClickLocal(index) {
    if (gameOver) return;
    if (board[index] !== "") return;

    board[index] = currentPlayer;
    const result = checkWinner(board);
    gameOver = result !== null || board.every((c) => c !== "");
    updateBoardUI();

    // Foco automático na próxima célula vazia para navegação por teclado
    setTimeout(() => {
      const primeiraCelulaVazia = document.querySelector('.cell:not([aria-disabled="true"])');
      if (primeiraCelulaVazia && !gameOver) {
        primeiraCelulaVazia.focus();
      }
    }, 100);

    if (gameOver) {
      endGame(result ? result.winner : "draw", board);
      return;
    }

    // Troca de jogador
    currentPlayer = currentPlayer === 'X' ? 'O' : 'X';

    if (gameMode === 'local-pvp') {
      setStatus(statusJogo, `Vez do jogador ${currentPlayer}`);
      announce(`Vez do jogador ${currentPlayer}.`);
    } else if (gameMode === 'local-cpu') {
      if (currentPlayer === 'X') {
        setStatus(statusJogo, "Sua vez (você é X)");
        announce("Sua vez de jogar.");
      } else {
        setStatus(statusJogo, "Computador está pensando...");
        announce("Computador está pensando...");
        setTimeout(() => jogadaCPU(), 700);
      }
    }
  }

  cells.forEach((cell, index) => {
    safeAddListener(cell, "click", () => handleCellClick(index));

    safeAddListener(cell, "keydown", (event) => {
      // Enter / Espaço marca a casa focada
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        handleCellClick(index);
        return;
      }

      if (!cells.includes(document.activeElement)) return;
      const startIndex = Number(document.activeElement.dataset.index);
      const startRow = Math.floor(startIndex / 3);
      const startCol = startIndex % 3;

      let dRow = 0, dCol = 0;
      switch (event.key) {
        case "ArrowRight": dCol = 1; break;
        case "ArrowLeft": dCol = -1; break;
        case "ArrowDown": dRow = 1; break;
        case "ArrowUp": dRow = -1; break;
        default: return;
      }
      event.preventDefault();

      // Anda na direção dada, pulando casas ocupadas, respeitando bordas (sem wrap)
      let moved = false;
      for (let step = 1; step <= 3; step++) {
        const nr = startRow + dRow * step;
        const nc = startCol + dCol * step;
        if (nr < 0 || nr > 2 || nc < 0 || nc > 2) break;
        const targetIndex = nr * 3 + nc;
        if (board[targetIndex] === "" && !gameOver) {
          cells[targetIndex].focus();
          cells[targetIndex].scrollIntoView({ behavior: "smooth", block: "center", inline: "center" });
          moved = true;
          break;
        }
      }

      // Nenhuma casa vazia nessa direção; tenta qualquer casa vazia restante
      if (!moved) {
        const primeiraVazia = document.querySelector('.cell:not([aria-disabled="true"])');
        if (primeiraVazia && primeiraVazia !== document.activeElement) {
          primeiraVazia.focus();
          primeiraVazia.scrollIntoView({ behavior: "smooth", block: "center", inline: "center" });
        }
      }
    });
  });

  safeAddListener(btnLerTabuleiro, "click", () => {
    const rows = [0, 1, 2].map((r) => {
      const items = [0, 1, 2].map((c) => {
        const val = board[r * 3 + c];
        return val === "" ? "vazio" : val;
      });
      return `Linha ${r + 1}: ${items.join(", ")}.`;
    });
    let vezTexto = "";
    if (gameMode === 'local-pvp') {
      vezTexto = `Vez do jogador ${currentPlayer}.`;
    } else if (gameMode === 'local-cpu') {
      vezTexto = currentPlayer === 'X' ? "Sua vez (você é X)." : "Vez do computador.";
    } else if (gameMode === 'online') {
      vezTexto = statusJogo.textContent;
    }
    announce(`${vezTexto} ${rows.join(" ")}`);
  });

  // ==================== INICIALIZAÇÃO ====================
  connect();
  showScreen("tela-modo");

  // Atalho global: L = ler tabuleiro (quando no jogo)
  safeAddListener(document, "keydown", (event) => {
    if (event.target.tagName === "INPUT" || event.target.tagName === "SELECT") return;
    if (event.key === "l" || event.key === "L") {
      if (telaJogo.classList.contains("active")) {
        btnLerTabuleiro.click();
      }
    }
  });
  } catch (e) {
    console.error("Erro no script:", e);
    const el = document.getElementById('debug-ws');
    if (el) el.textContent = "Erro: " + e.message;
  }
})();
