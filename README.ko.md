<p align="center">
  <a href="README.md">English</a> |
  <a href="README.zh-CN.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <strong>한국어</strong> |
  <a href="README.fr.md">Français</a>
</p>

# VoiceInput

**macOS 14+**(SwiftUI / AppKit) 및 **Windows 10/11**(.NET 8 WPF)용 초고속 프라이버시 푸시투토크(Push-to-Talk) 음성 입력기입니다.

🌐 **공식 웹사이트**: [https://voice.shameless.top/?lang=ko](https://voice.shameless.top/?lang=ko) · 📦 **다운로드**: [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest)

**`Fn`**(또는 **`오른쪽 Option`** / **`오른쪽 Command`** / **`오른쪽 Ctrl`**) 키를 누른 채 말하고 손을 떼면, 문장부호와 교정이 완료된 텍스트가 현재 입력창에 즉시 입력됩니다.

---

## 주요 기능

- **Top-3 다국어 ASR 엔진 & 다중 구절 병렬 디코딩**:
  - **#1 Qwen3-ASR (DashScope)** — 영어·중국어·일본어·한국어·프랑스어 혼용 발화 최고 정확도.
  - **#2 로컬 오프라인 Whisper Large v3 Turbo Q5** — Apple Silicon Metal Flash-Attention 상주 서버, 5분 유휴 시 자동 절전(~700 MB 메모리 반환), ModelScope / HF-Mirror / Hugging Face 원클릭 다운로드.
  - **#3 초고속 클라우드 ASR** — SenseVoiceSmall, Groq Whisper, OpenAI 호환 API 지원.
- **온디바이스 `vDSP` 오디오 향상 & 화자 성문 필터**:
  - 0.8ms 미만의 Apple Accelerate `vDSP` 전처리: DC 오프셋 제거, 80 Hz 하이패스 필터, 피크 안전 AGC 자동 증폭.
  - **100% 로컬 화자 성문**: 3회 발화 후 18차원 성문을 기기 내에 학습하여 주변 타인의 끼어들기 음성을 자동 필터링합니다.
- **멀티 앱 동시 받아쓰기**:
  - 이전 발화가 변환·AI 교정 중이어도 같은 앱이나 다른 앱에서 즉시 다음 녹음을 시작할 수 있습니다.
  - 세션별 포커스 잠금과 안전한 한영/CJK 입력기 전환 붙여넣기(선택적 자동 Enter 전송 지원).
- **스마트 문장부호, 드래프트 패드 & 0ms LLM 캐시**:
  - 지연 없는 억양 문장부호, 로컬 기술 용어 즉시 교정, 0ms LRU 캐시, 편집 가능한 플로팅 드래프트 패드 및 50개 검색 히스토리 제공.

---

## 빠른 설치

### macOS (터미널 한 줄 설치)

```bash
curl -fsSL https://raw.githubusercontent.com/acshameless/voice-input/main/install.sh | sh
```

Windows(`.zip`) 및 macOS(`.dmg`) 설치 파일은 [GitHub Releases](https://github.com/acshameless/voice-input/releases/latest)에서 다운로드할 수 있습니다.

## 개인정보 보호 및 경량 리소스

- 성문·어휘·히스토리는 **100% 로컬 기기 저장**, 숨겨진 텔레메트리 없음.
- API 키는 macOS Keychain / Windows DPAPI에 암호화 저장(HTTPS 강제).
- 대기 시 메모리 약 **35 MB / CPU 0%**.

## 라이선스

MIT — 자세한 내용은 [LICENSE](LICENSE)를 참고하세요.
