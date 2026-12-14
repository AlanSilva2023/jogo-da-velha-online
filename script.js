(() => {
  "use strict";

  const WINNING_LINES = [
    [0, 1, 2], // Linha 1
    [3, 4, 5], // Linha 2
    [6, 7, 8], // Linha 3
    [0, 3, 6], // Coluna 1
    [1, 4, 7], // Coluna 2
    [2, 5, 8], // Coluna 3
    [0, 4, 8], // Diagonal principal
    [2, 4, 6]  // Diagonal secundária
  ];

  // Estado do jogo
  let board = Array(9).fill("");
  let currentPlayer = "X";
  let gameOver = false;
  let winningLine = [];
  let isCpuThinking = false;
  let gameMode = "pvp"; // pvp | cpu-facil | cpu-medio | cpu-dificil

  let scores = { X: 0, O: 0, draw: 0 };
  let soundEnabled = true;
  let vibrationEnabled = true;
  let highContrastEnabled = false;

  // Contexto de áudio (Web Audio API)
  let audioCtx = null;

  // Elementos DOM
  const cells = Array.from(document.querySelectorAll(".cell"));
  const statusEl = document.getElementById("status-jogo");
  const urgentAnnouncer = document.getElementById("anunciador-urgente");
  const politeAnnouncer = document.getElementById("anunciador-educado");

  const btnReadBoard = document.getElementById("btn-ler-tabuleiro");
  const btnRestart = document.getElementById("btn-reiniciar");
  const btnResetScore = document.getElementById("btn-zerar-placar");
  const selectMode = document.getElementById("select-modo");
  const btnSound = document.getElementById("btn-som");
  const btnVibration = document.getElementById("btn-vibracao");
  const btnContrast = document.getElementById("btn-contraste");

  const scoreXEl = document.getElementById("placar-x");
  const scoreOEl = document.getElementById("placar-o");
  const scoreDrawEl = document.getElementById("placar-empate");
  const labelOEl = document.getElementById("label-placar-o");

  // Anuncia texto no TalkBack garantindo releitura mesmo se o texto se repetir
  function announce(message, priority = "assertive") {
    const target = priority === "assertive" ? urgentAnnouncer : politeAnnouncer;
    target.textContent = "";
    window.setTimeout(() => {
      target.textContent = message;
    }, 50);
  }

  // Feedback sonoro sintetizado (sem arquivos externos)
  function playTone(freq, duration = 0.12, type = "sine", delay = 0) {
    if (!soundEnabled) return;
    try {
      if (!audioCtx) {
        const AudioContextClass = window.AudioContext || window.webkitAudioContext;
        if (!AudioContextClass) return;
        audioCtx = new AudioContextClass();
      }
      if (audioCtx.state === "suspended") {
        audioCtx.resume();
      }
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
    } catch {
      // Ignora falhas de áudio em navegadores restritos
    }
  }

  function playSoundEffect(kind) {
    if (kind === "X") {
      playTone(523.25, 0.12, "sine"); // Dó 5
    } else if (kind === "O") {
      playTone(392.0, 0.12, "triangle"); // Sol 4
    } else if (kind === "error") {
      playTone(180, 0.18, "sawtooth");
    } else if (kind === "win") {
      playTone(523.25, 0.12, "sine", 0);
      playTone(659.25, 0.12, "sine", 0.13);
      playTone(783.99, 0.25, "sine", 0.26);
    } else if (kind === "draw") {
      playTone(330, 0.15, "sine", 0);
      playTone(293.66, 0.2, "sine", 0.16);
    }
  }

  function vibrate(pattern) {
    if (!vibrationEnabled || !navigator.vibrate) return;
    try {
      navigator.vibrate(pattern);
    } catch {
      // Ignora caso o dispositivo não suporte vibração
    }
  }

  function getPlayerName(player) {
    if (player === "O" && gameMode !== "pvp") {
      return "Computador, letra O";
    }
    return `Jogador ${player}`;
  }

  function getCellLabel(index) {
    const row = Math.floor(index / 3) + 1;
    const col = (index % 3) + 1;
    const value = board[index];
    let stateText = "vazio";

    if (value === "X" || value === "O") {
      stateText = `marcado com ${value}`;
    }

    if (winningLine.includes(index)) {
      stateText += ", faz parte da linha vencedora";
    }

    return `Linha ${row}, coluna ${col}, ${stateText}`;
  }

  function updateBoardUI() {
    cells.forEach((cell, index) => {
      const value = board[index];
      cell.textContent = value;
      cell.setAttribute("aria-label", getCellLabel(index));

      // Mantém a casa focável para o TalkBack poder inspecionar, usando aria-disabled
      const isOccupiedOrOver = value !== "" || gameOver;
      cell.setAttribute("aria-disabled", isOccupiedOrOver ? "true" : "false");

      cell.classList.toggle("mark-x", value === "X");
      cell.classList.toggle("mark-o", value === "O");
      cell.classList.toggle("winning-cell", winningLine.includes(index));
    });
  }

  function updateScoreUI() {
    scoreXEl.textContent = String(scores.X);
    scoreOEl.textContent = String(scores.O);
    scoreDrawEl.textContent = String(scores.draw);
    labelOEl.textContent = gameMode === "pvp" ? "Jogador O" : "Computador (O)";
  }

  function checkWinner(currentBoard) {
    for (const line of WINNING_LINES) {
      const [a, b, c] = line;
      if (currentBoard[a] && currentBoard[a] === currentBoard[b] && currentBoard[a] === currentBoard[c]) {
        return { winner: currentBoard[a], line };
      }
    }
    if (currentBoard.every((cell) => cell !== "")) {
      return { winner: "draw", line: [] };
    }
    return null;
  }

  function handleCellActivation(index) {
    if (isCpuThinking) {
      announce("Aguarde a jogada do computador.");
      return;
    }

    if (gameOver) {
      playSoundEffect("error");
      vibrate([40, 40, 40]);
      announce("A partida já terminou. Acione o botão Nova partida para jogar novamente.");
      return;
    }

    if (board[index] !== "") {
      playSoundEffect("error");
      vibrate([40, 40, 40]);
      const row = Math.floor(index / 3) + 1;
      const col = (index % 3) + 1;
      announce(`Linha ${row}, coluna ${col} já está ocupada por ${board[index]}. Escolha uma casa vazia.`);
      return;
    }

    makeMove(index, currentPlayer);
  }

  function makeMove(index, player) {
    board[index] = player;
    const row = Math.floor(index / 3) + 1;
    const col = (index % 3) + 1;

    playSoundEffect(player);
    vibrate(30);

    const result = checkWinner(board);
    if (result) {
      gameOver = true;
      winningLine = result.line;
      updateBoardUI();

      if (result.winner === "draw") {
        scores.draw += 1;
        updateScoreUI();
        playSoundEffect("draw");
        vibrate([60, 40, 60]);
        const msg = `Empate! ${getPlayerName(player)} marcou linha ${row}, coluna ${col}. Ninguém venceu. Acione Nova partida para jogar de novo.`;
        statusEl.textContent = "Empate! Ninguém venceu esta partida.";
        announce(msg);
      } else {
        scores[result.winner] += 1;
        updateScoreUI();
        playSoundEffect("win");
        vibrate([80, 50, 80, 50, 140]);
        const winnerName = getPlayerName(result.winner);
        const msg = `Vitória de ${winnerName}! Marcou linha ${row}, coluna ${col}. Acione Nova partida para jogar de novo.`;
        statusEl.textContent = `Vitória de ${winnerName}!`;
        announce(msg);
      }
      return;
    }

    currentPlayer = player === "X" ? "O" : "X";
    updateBoardUI();

    if (gameMode !== "pvp" && currentPlayer === "O") {
      statusEl.textContent = "Vez do computador. Pensando...";
      announce(`Você marcou X na linha ${row}, coluna ${col}. Vez do computador.`);
      isCpuThinking = true;
      window.setTimeout(() => {
        const cpuIndex = chooseCpuMove();
        isCpuThinking = false;
        if (cpuIndex !== -1 && !gameOver) {
          makeMove(cpuIndex, "O");
        }
      }, 650);
    } else {
      const nextName = getPlayerName(currentPlayer);
      statusEl.textContent = `Vez de ${nextName}.`;
      announce(`${getPlayerName(player)} marcou ${player} na linha ${row}, coluna ${col}. Agora é a vez de ${nextName}.`);
    }
  }

  // Inteligência Artificial (Fácil, Médio, Difícil)
  function getAvailableIndices(b) {
    const available = [];
    for (let i = 0; i < b.length; i++) {
      if (b[i] === "") available.push(i);
    }
    return available;
  }

  function chooseCpuMove() {
    const available = getAvailableIndices(board);
    if (available.length === 0) return -1;

    if (gameMode === "cpu-facil") {
      return available[Math.floor(Math.random() * available.length)];
    }

    if (gameMode === "cpu-medio") {
      // 50% de chance de jogar perfeitamente, 50% aleatório
      if (Math.random() < 0.5) {
        return available[Math.floor(Math.random() * available.length)];
      }
      return getBestMove(board);
    }

    // Difícil: Minimax perfeito
    return getBestMove(board);
  }

  function minimax(b, depth, isMaximizing) {
    const result = checkWinner(b);
    if (result) {
      if (result.winner === "O") return 10 - depth;
      if (result.winner === "X") return depth - 10;
      return 0;
    }

    if (isMaximizing) {
      let bestScore = -Infinity;
      for (let i = 0; i < 9; i++) {
        if (b[i] === "") {
          b[i] = "O";
          const score = minimax(b, depth + 1, false);
          b[i] = "";
          bestScore = Math.max(score, bestScore);
        }
      }
      return bestScore;
    } else {
      let bestScore = Infinity;
      for (let i = 0; i < 9; i++) {
        if (b[i] === "") {
          b[i] = "X";
          const score = minimax(b, depth + 1, true);
          b[i] = "";
          bestScore = Math.min(score, bestScore);
        }
      }
      return bestScore;
    }
  }

  function getBestMove(b) {
    let bestScore = -Infinity;
    let move = -1;
    const copy = [...b];
    for (let i = 0; i < 9; i++) {
      if (copy[i] === "") {
        copy[i] = "O";
        const score = minimax(copy, 0, false);
        copy[i] = "";
        if (score > bestScore) {
          bestScore = score;
          move = i;
        }
      }
    }
    return move;
  }

  // Resumo completo do tabuleiro para o TalkBack
  function readBoardSummary() {
    const rows = [0, 1, 2].map((r) => {
      const items = [0, 1, 2].map((c) => {
        const val = board[r * 3 + c];
        return val === "" ? "vazio" : val;
      });
      return `Linha ${r + 1}: ${items.join(", ")}.`;
    });

    const header = gameOver
      ? statusEl.textContent
      : `Vez de ${getPlayerName(currentPlayer)}.`;

    announce(`${header} ${rows.join(" ")}`);
  }

  function restartGame(silent = false) {
    board = Array(9).fill("");
    currentPlayer = "X";
    gameOver = false;
    winningLine = [];
    isCpuThinking = false;
    updateBoardUI();
    statusEl.textContent = "Vez do jogador X. Escolha uma casa vazia no tabuleiro.";
    if (!silent) {
      vibrate(25);
      announce("Nova partida iniciada. Tabuleiro limpo. Vez do jogador X.");
      cells[0].focus();
    }
  }

  // Eventos das casas (clique / toque duplo do TalkBack e setas do teclado)
  cells.forEach((cell, index) => {
    cell.addEventListener("click", () => handleCellActivation(index));

    cell.addEventListener("keydown", (event) => {
      const row = Math.floor(index / 3);
      const col = index % 3;
      let targetIndex = null;

      switch (event.key) {
        case "ArrowRight":
          targetIndex = row * 3 + ((col + 1) % 3);
          break;
        case "ArrowLeft":
          targetIndex = row * 3 + ((col + 2) % 3);
          break;
        case "ArrowDown":
          targetIndex = ((row + 1) % 3) * 3 + col;
          break;
        case "ArrowUp":
          targetIndex = ((row + 2) % 3) * 3 + col;
          break;
        default:
          return;
      }

      event.preventDefault();
      cells[targetIndex].focus();
    });
  });

  // Atalhos globais para teclado externo
  document.addEventListener("keydown", (event) => {
    if (event.target.tagName === "SELECT" || event.target.tagName === "INPUT") return;
    if (event.key === "l" || event.key === "L") {
      readBoardSummary();
    } else if (event.key === "r" || event.key === "R") {
      restartGame();
    }
  });

  btnReadBoard.addEventListener("click", readBoardSummary);
  btnRestart.addEventListener("click", () => restartGame(false));

  btnResetScore.addEventListener("click", () => {
    scores = { X: 0, O: 0, draw: 0 };
    updateScoreUI();
    vibrate(25);
    announce("Placar zerado.");
  });

  selectMode.addEventListener("change", (event) => {
    gameMode = event.target.value;
    updateScoreUI();
    restartGame(true);
    const modeText = event.target.options[event.target.selectedIndex].text;
    announce(`Modo alterado para ${modeText}. Nova partida iniciada. Vez do jogador X.`);
  });

  btnSound.addEventListener("click", () => {
    soundEnabled = !soundEnabled;
    btnSound.setAttribute("aria-pressed", String(soundEnabled));
    btnSound.textContent = `Sons: ${soundEnabled ? "Ativado" : "Desativado"}`;
    if (soundEnabled) playSoundEffect("X");
    announce(`Sons ${soundEnabled ? "ativados" : "desativados"}.`);
  });

  btnVibration.addEventListener("click", () => {
    vibrationEnabled = !vibrationEnabled;
    btnVibration.setAttribute("aria-pressed", String(vibrationEnabled));
    btnVibration.textContent = `Vibração: ${vibrationEnabled ? "Ativada" : "Desativada"}`;
    if (vibrationEnabled) vibrate(40);
    announce(`Vibração ${vibrationEnabled ? "ativada" : "desativada"}.`);
  });

  btnContrast.addEventListener("click", () => {
    highContrastEnabled = !highContrastEnabled;
    btnContrast.setAttribute("aria-pressed", String(highContrastEnabled));
    btnContrast.textContent = `Alto contraste: ${highContrastEnabled ? "Ativado" : "Desativado"}`;
    if (highContrastEnabled) {
      document.documentElement.setAttribute("data-theme", "high-contrast");
    } else {
      document.documentElement.removeAttribute("data-theme");
    }
    announce(`Modo de alto contraste ${highContrastEnabled ? "ativado" : "desativado"}.`);
  });

  // Inicialização
  updateBoardUI();
  updateScoreUI();
})();
