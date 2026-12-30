# Jogo da Velha Online

Jogo da velha online feito em Flutter, com atenção especial à acessibilidade para pessoas que usam leitor de tela.

Versão atual: **2.1.0+23**

## O que é

Um jogo da velha para jogar online contra outra pessoa, pensado desde o início para ser usado também com tecnologias assistivas, como o TalkBack no Android.

A acessibilidade não é um extra neste projeto: ela faz parte do desenho do jogo. Se você encontrar uma barreira — algo que o leitor de tela não anuncia, um botão difícil de alcançar ou uma informação que só aparece visualmente — isso é um bug, e relatos são muito bem-vindos.

## Como baixar

O Android recebe atualizações pelo próprio aplicativo: novas versões são publicadas como releases aqui no GitHub, com o APK anexado, e o jogo verifica se há uma versão mais nova.

## Como rodar o projeto

Pré-requisito: [Flutter](https://docs.flutter.dev/get-started/install) instalado.

```bash
git clone https://github.com/AlanSilva2023/jogo-da-velha-online.git
cd jogo-da-velha-online
flutter pub get
flutter run
```

## Estrutura

- `lib/main.dart` — telas e lógica principal do jogo
- `lib/update_service.dart` — verificação e instalação de atualizações
- `lib/log_service.dart` — registro de logs para depuração

A comunicação com o servidor usa WebSocket (`web_socket_channel`).

## Encontrou uma barreira de acessibilidade?

Abra uma [issue](https://github.com/AlanSilva2023/jogo-da-velha-online/issues) contando:

1. Em que tela você estava
2. O que você esperava ouvir ou conseguir fazer
3. O que aconteceu de fato
4. Seu aparelho e a versão do leitor de tela, se souber

Relatos de quem usa leitor de tela no dia a dia são a forma mais valiosa de melhorar este jogo.
