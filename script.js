(() => {
  "use strict";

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
  let mySymbol = null;           // 'X' ou 'O' na partida atual
  let board = Array(9).fill("");
  let gameOver = false;
  let winningLine = [];

  let soundEnabled = true;
  let vibrationEnabled = true;
  let highContrastEnabled = false;

  // Convite pendente recebido
  let pendingInvite = null;      // { from, gameId }

  // Contexto de áudio (Web Audio API)
  let audioCtx = null;

  // ==================== DOM ====================
  const telaLogin = document.getElementById("tela-login");
  const telaLobby = document.getElementById("tela-lobby");
  const telaJogo = document.getElementById("tela-jogo");

  const loginNome = document.getElementById("login-nome");
  const loginSenha = document.getElementById("login-senha");
  const btnLogin = document.getElementById("btn-login");
  const btnRegister = document.getElementById("btn-register");
  const loginMsg = document.getElementById("login-msg");

  const lobbyNome = document.getElementById("lobby-nome");
  const lobbyStatus = document.getElementById("lobby-status");
  const btnLogout = document.getElementById("btn-logout");
  const listaOnline = document.getElementById("lista-online");

  const statusJogo = document.getElementById("status-jogo");
  const btnSairPartida = document.getElementById("btn-sair-partida");
  const btnLerTabuleiro = document.getElementById("btn-ler-tabuleiro");
  const btnDesistir = document.getElementById("btn-desistir");

  const cells = Array.from(document.querySelectorAll(".cell"));
  const tabuleiro = document.getElementById("tabuleiro");

  const urgentAnnouncer = document.getElementById("anunciador-urgente");
  const politeAnnouncer = document.getElementById("anunciador-educado");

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

  // ==================== WEBSOCKET ====================
  function connect() {
    socket = new WebSocket(WS_URL);

    socket.onopen = () => {
      console.log("WebSocket conectado");
      setStatus(lobbyStatus, "Conectado ao servidor");
      // Enviar mensagens pendentes na fila
      while (sendQueue.length > 0) {
        const pending = sendQueue.shift();
        socket.send(JSON.stringify(pending));
      }
    };

    socket.onclose = () => {
      console.log("WebSocket desconectado");
      setStatus(lobbyStatus, "Desconectado do servidor");
      announce("Conexão com o servidor perdida.");
    };

    socket.onerror = (e) => {
      console.error("Erro WebSocket:", e);
      setStatus(lobbyStatus, "Erro de conexão");
    };

    socket.onmessage = (event) => {
      let data;
      try { data = JSON.parse(event.data); } catch { return; }
      handleMessage(data);
    };
  }

  // Fila de mensagens pendentes enquanto o socket não está aberto
  let sendQueue = [];

  function send(data) {
    if (socket && socket.readyState === WebSocket.OPEN) {
      socket.send(JSON.stringify(data));
      // Enviar mensagens pendentes na fila
      while (sendQueue.length > 0) {
        const pending = sendQueue.shift();
        socket.send(JSON.stringify(pending));
      }
    } else {
      // Enfileirar para enviar quando o socket abrir
      sendQueue.push(data);
      if (socket && socket.readyState !== WebSocket.OPEN && socket.readyState !== WebSocket.CONNECTING) {
        // Socket fechou ou não existe, tentar reconectar
        connect();
      }
    }
  }

  function handleMessage(data) {
    const type = data.type;

    switch (type) {
      case "ok":
        loginMsg.textContent = data.message || "";
        loginMsg.style.color = "var(--primary)";
        // Se o servidor retornou userId, é um login bem-sucedido
        if (data.userId) {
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
        if (!aceitar) {
          pendingInvite = null;
        }
        break;

      case "invite_accepted":
        enterGame(data.gameId, data.you, data.opponent);
        break;

      case "game_start":
        enterGame(data.gameId, data.you, data.opponent);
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
        leaveGame();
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

  btnLogin.addEventListener("click", () => doLogin(false));
  btnRegister.addEventListener("click", () => {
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

  loginSenha.addEventListener("keydown", (e) => {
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
        <button type="button" class="btn btn-convidar btn-convidar" data-target="${u.name}">Convidar</button>
      `;
      div.querySelector(".btn-convidar").addEventListener("click", () => {
        send({ type: "invite", target: u.name });
      });
      listaOnline.appendChild(div);
    }
  }

  btnLogout.addEventListener("click", () => {
    if (socket) socket.close();
    userId = null;
    userName = null;
    currentGameId = null;
    mySymbol = null;
    showScreen("tela-login");
    loginNome.value = "";
    loginSenha.value = "";
    loginMsg.textContent = "";
  });

  // ==================== PARTIDA ====================
  function enterGame(gameId, symbol, opponent) {
    currentGameId = gameId;
    mySymbol = symbol;
    board = Array(9).fill("");
    gameOver = false;
    winningLine = [];

    showScreen("tela-jogo");
    setStatus(statusJogo, `Sua vez: ${mySymbol === "X" ? "sua" : "aguardando " + opponent}`);
    announce(`Partida iniciada. Você é ${mySymbol}. Oponente: ${opponent}.`);
    updateBoardUI();

    // Se for O, aguarda o X jogar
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

  function leaveGame() {
    if (currentGameId && socket) {
      send({ type: "leave" });
    }
    currentGameId = null;
    mySymbol = null;
    board = Array(9).fill("");
    gameOver = false;
    winningLine = [];
    showScreen("tela-lobby");
  }

  btnSairPartida.addEventListener("click", () => {
    if (currentGameId) {
      if (confirm("Sair da partida atual?")) leaveGame();
    } else {
      leaveGame();
    }
  });

  btnDesistir.addEventListener("click", () => {
    if (!currentGameId) return;
    if (confirm("Desistir da partida?")) {
      send({ type: "resign", gameId: currentGameId });
    }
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
    const minhaVez = !gameOver && board.every((c, i) => c === "" || true) && (gameOver === false) && (currentGameId !== null);
    // Determina se é a vez do jogador local baseado no turno do servidor
    // O servidor envia o turno via move_made; aqui usamos gameOver para bloquear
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
    if (!currentGameId || !mySymbol) {
      announce("Não há partida ativa.");
      return;
    }
    // Envia jogada ao servidor; o servidor valida se é a vez deste jogador
    send({ type: "move", gameId: currentGameId, position: index, player: mySymbol });
  }

  cells.forEach((cell, index) => {
    cell.addEventListener("click", () => handleCellClick(index));
    cell.addEventListener("keydown", (event) => {
      const row = Math.floor(index / 3);
      const col = index % 3;
      let targetIndex = null;
      switch (event.key) {
        case "ArrowRight": targetIndex = row * 3 + ((col + 1) % 3); break;
        case "ArrowLeft": targetIndex = row * 3 + ((col + 2) % 3); break;
        case "ArrowDown": targetIndex = ((row + 1) % 3) * 3 + col; break;
        case "ArrowUp": targetIndex = ((row + 2) % 3) * 3 + col; break;
        default: return;
      }
      event.preventDefault();
      cells[targetIndex].focus();
    });
  });

  btnLerTabuleiro.addEventListener("click", () => {
    const rows = [0, 1, 2].map((r) => {
      const items = [0, 1, 2].map((c) => {
        const val = board[r * 3 + c];
        return val === "" ? "vazio" : val;
      });
      return `Linha ${r + 1}: ${items.join(", ")}.`;
    });
    const header = gameOver ? statusJogo.textContent : `Vez de ${mySymbol === "X" ? "você (X)" : "oponente (O)"}.`;
    announce(`${header} ${rows.join(" ")}`);
  });

  // ==================== INICIALIZAÇÃO ====================
  connect();
  showScreen("tela-login");

  // Atalho global: L = ler tabuleiro (quando no jogo)
  document.addEventListener("keydown", (event) => {
    if (event.target.tagName === "INPUT" || event.target.tagName === "SELECT") return;
    if (event.key === "l" || event.key === "L") {
      if (telaJogo.classList.contains("active")) {
        btnLerTabuleiro.click();
      }
    }
  });
})();
