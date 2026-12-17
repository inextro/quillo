# 앱 전체: 업데이트, 이름, 시험 모드

## 이름과 호환

- 보이는 이름만 Quillo다. bundle ID `com.inextro.paperlibrary`, App Support `PaperLibrary`, `paperlibrary://`, `X-PaperLibrary`, Swift 타깃 이름은 그대로 둔다. [결정]
  이유: 바꾸면 기존 설치의 데이터·설정·업데이트 경로가 끊긴다.
- PaperLibrary 1.0.3~1.0.4는 스스로 Quillo로 업데이트하고, 처음 켤 때 `PaperLibrary.app` → `Quillo.app`으로 이름을 바꾼다. 그래서 릴리스에 같은 앱을 `PaperLibrary-<버전>.zip`으로도 올린다. [결정]
- PaperMark 사용자의 색·단축키·열린 파일은 처음 켤 때 넘어온다. [결정]
- GitHub 저장소는 `inextro/quillo`(옛 `inextro/pdf-reader`는 GitHub가 넘겨 준다). 옛 이름으로 새 저장소를 만들면 안 된다. [결정]

## 단축키

- 리더·서재·탭 단축키는 모두 Settings → Shortcuts에서 바꾼다. 왼쪽 칸은 리더, 오른쪽 칸은 서재·탭(Open PDF, Add by Identifier, Import from Zotero, Close Tab·Window, Copy Citation·BibTeX, Delete, Inspector, Library, 앞뒤 탭)과 누르고 있는 키(While Held). [결정]
  이유: 모든 단축키를 바꿀 수 있어야 한다(2026-12-17).
- macOS 표준 단축키(Quit, Save, Undo·Redo, Cut·Copy·Paste, Select All, Hide, Minimize, Settings)는 바꾸지 않고, 다른 명령에 줄 수도 없다. [가정]
- 다른 명령이 쓰던 키를 고르면 그 명령은 비운다. 약어 BibTeX는 Copy BibTeX에 ⌥를 더한 키일 때만 ⌥를 누르면 그 자리에 바뀌어 보인다. [가정]
- AC: `pmcheck --shortcuts-preview <png>`로 Shortcuts 탭을 창 없이 그려 확인한다. (pmcheck)

## 업데이트

- 하루 한 번 GitHub에서 새 릴리스를 확인하고 바뀐 점을 보인다. Install and Relaunch로 제자리 업데이트. Settings에서 매일 확인을 끈다. [미확인]
- 업데이트는 이름이 `<자기 이름>-<버전>.zip`인 파일만 받는다. [가정]
- AC: 새 버전 감지와 zip 고르기. (pmcheck)

## 버전 규칙

- 셋째 자리 = 수정·다듬기, 둘째 = 새 기능이 하나라도 있을 때, 첫째 = 예전 버전과 안 맞는 변경. 1.1.0부터. [결정]
- 1.0.12는 없던 일로 했다(릴리스·태그·커밋 기록 모두 지움). 다시 쓰지 않는다. [결정]

## 시험 모드

- `./scripts/build-app.sh --test`로 만든 Quillo Test.app은 bundle ID `.test`, 데이터 `App Support/PaperLibrary-Test`, 설정도 따로다. 업데이트 확인·기본 PDF 앱 묻기·확장 안내를 하지 않는다. [결정]
- 시험 앱의 커넥터 포트는 23121이다. 실제 Quillo(23120)를 켠 채로 시험 앱을 띄워 검증할 수 있고, 크롬 확장은 23120으로만 보내므로 시험 앱에 저장되지 않는다. [결정]
  - AC: 실제 Quillo가 켜져 있어도 시험 앱이 23121에서 요청을 받는다. (verify)
  이유: 실제 서재를 건드리지 않고 처음부터 끝까지 시험하려고.
- 시험 앱은 `paperlibrary://` 링크를 등록하지 않고, PDF를 여는 앱으로 뽑히지 않는다(문서 종류의 순위가 None). 앱 안에서는 PDF 탭을 연다. [가정]
  - 2026-12-17까지는 PDF 문서 종류를 통째로 지워서 시험 앱이 PDF 탭을 하나도 열지 못했다.
  이유: 등록하면 크롬 확장이 꺼진 Quillo를 켤 때 macOS가 시험 앱을 골랐다(2026-12-02).
