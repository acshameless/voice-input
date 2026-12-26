<p align="center">
  <a href="README.md">English</a> |
  <a href="README.zh-CN.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <strong>Français</strong>
</p>

# VoiceInput

Dictée vocale push-to-talk ultra-rapide et respectueuse de la vie privée pour **macOS 14+** (SwiftUI / AppKit) et **Windows 10/11** (.NET 8 WPF).

🌐 **Site officiel** : [https://voice.shameless.top/?lang=fr](https://voice.shameless.top/?lang=fr) · 📦 **Téléchargements** : [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest)

Maintenez **`Fn`** (ou **`Option droite`** / **`Command droite`** / **`Ctrl droite`**) pour dicter dans n’importe quelle application, puis relâchez pour insérer instantanément le texte ponctué et corrigé au curseur.

---

## Fonctionnalités Clés

- **Top 3 Moteurs ASR Multilingues & Décodage Parallèle** :
  - **#1 Qwen3-ASR (DashScope)** — référence pour le multilingue et l’alternance EN / ZH / JA / KO / FR.
  - **#2 Whisper Large v3 Turbo Q5 hors-ligne** — serveur local Apple Silicon Metal Flash-Attention avec mise en veille auto après 5 min d’inactivité (libère ~700 Mo RAM) et téléchargement via ModelScope, HF-Mirror ou Hugging Face.
  - **#3 ASR Cloud ultra-rapide** — SenseVoiceSmall, Groq Whisper, OpenAI ou tout serveur compatible `/audio/transcriptions`.
- **Frontal Audio `vDSP` & Empreinte Vocale Locale** :
  - Traitement Apple Accelerate `vDSP` en < 0,8 ms : suppression du décalage DC, filtre passe-haut 80 Hz et contrôle automatique de gain (AGC) sans écrêtage.
  - **Empreinte vocale 100 % locale** : apprend votre signature vocale 18D après 3 dictées pour écarter automatiquement les voix en arrière-plan.
- **Dictée Concurrente Multi-Applications** :
  - Relancez immédiatement une nouvelle dictée pendant que la précédente est encore en cours de transcription ou d’affinage — dans la même fenêtre ou une autre application.
  - Verrouillage strict du focus par session, collage compatible IME et envoi automatique par Entrée en option.
- **Ponctuation Intelligente, Brouillon Flottant & Cache LLM 0ms** :
  - Ponctuation selon le ton, correction instantanée des termes techniques sans LLM, cache LRU 0ms, panneau flottant éditable et historique local de 50 entrées.

---

## Installation Rapide

### macOS (installation en une ligne)

```bash
curl -fsSL https://raw.githubusercontent.com/acshameless/voice-input/main/install.sh | sh
```

Les installateurs macOS (`.dmg`) et Windows (`.zip`) sont disponibles sur [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest).

## Confidentialité & Empreinte Plume

- **Zéro télémétrie** : empreinte vocale, vocabulaire et historique restent 100 % sur votre appareil.
- **Stockage natif des secrets** : clés API chiffrées dans le Trousseau macOS ou Windows DPAPI, HTTPS obligatoire.
- **Très faible consommation** : ~**35 Mo RAM / 0 % CPU** au repos.

## Licence

MIT — voir [LICENSE](LICENSE).
