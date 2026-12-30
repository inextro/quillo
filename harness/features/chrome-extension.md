# 크롬 확장 Save to Quillo

크롬에서 보고 있는 논문을 PDF와 함께 서재에 저장한다. 코드 `Extension/Chrome`, 테스트 `Extension/tests`(`node --test Extension/tests`).
설계 기록: [design/library-design.md](../design/library-design.md) §9.

## 설치와 연결

- 웹 스토어에 올리지 않고 개발자 모드로 로드한다. 앱 안에 들어 있고, 설치할 때 `App Support/PaperLibrary/ChromeExtension`으로 복사한다. [결정]
- 켤 때 설치된 사본이 앱 안의 것과 다르면 새 파일로 바꾼다(앱 업데이트 뒤). [결정]
  - AC: 옛 사본이 있는 채로 켜면 앱 안의 것과 같아진다. (verify)
- 확장은 파일이 바뀐 것을 보고 1분 안에 스스로 다시 불러온다. Chrome에서 Reload를 누르지 않아도 된다. 저장이나 DBLP 조회 중이면 끝난 뒤에 한다. [결정]
  - 빌드가 확장 파일의 지문을 manifest `version_name`에 넣고, 확장이 디스크의 manifest와 비교한다.
  - 이 기능이 없던 옛 확장(1.2.0까지)을 바꿨을 때만 한 번 Reload를 누르라고 알린다.
  - AC: 빌드한 앱 안 manifest에 `version_name`이 `<version>+<지문>`으로 들어 있다. (pmcheck 아님, 빌드 산출물로 확인)
  - AC: 설치된 확장이 새 파일을 받은 뒤 1분 안에 새 버전으로 동작한다. (수동, 다음 업데이트 때 Chrome에서)
- Quillo → Install Chrome Extension…이 설치 단계를 안내한다. [미확인]
- 확장은 앱의 로컬 서버(127.0.0.1:23120, 헤더 `X-PaperLibrary: 1`)와 이야기한다. Quillo가 꺼져 있으면 `paperlibrary://`로 켠다. [가정]
- workspace를 고르기 전에는 Quillo를 열어 workspace를 고르라고 안내한다. [미확인]

## 저장

- 지금 페이지의 논문을 PDF와 함께 사이드바에서 마지막으로 본 컬렉션에 저장한다(All Items 등으로 옮겨 가거나 앱을 다시 켜도 기억한다). 페이지 메타데이터를 읽고 CrossRef·arXiv로 채운다. [결정]
- arXiv 논문의 출판본을 찾을 때 CrossRef를 20초까지 기다린다. 그래도 못 받으면 arXiv 정보로 저장하고, 출판본을 확인하지 못했다고 팝업에 알린다. 출판본이 없는 것과 구별한다. [결정] (2026-12-30)
  이유: CrossRef가 느릴 때(6~13초) 학회 논문이 아무 안내 없이 프리프린트로 저장됐다. Chrome이 응답을 30초까지만 기다려서 arXiv 8초와 합쳐 그 안에 끝낸다.
  - AC: CrossRef가 시간을 넘기거나 오류를 내면 warnings에 적히고, 출판본이 없을 뿐이면 적히지 않는다. (pmcheck)
- arXiv나 CrossRef가 요청을 제한하거나(429) 오류를 내면 조회에 실패했다고 알리고, 논문이나 DOI가 없다고 하지 않는다. [결정] (2026-12-30)
  - AC: 429·503과 없는 번호의 안내가 다르다. (pmcheck)
- 다른 컬렉션이면 팝업에서 바꾼다. 저장된 논문이 PDF와 함께 그리로 옮겨진다. [결정]
- 팝업의 컬렉션 목록에 Unfiled는 없다. 이유: 논문은 늘 컬렉션에 속한다(2026-12-27). [결정]
- 마지막에 본 컬렉션이 없거나 지워졌으면 저장하지 않고 `Choose a collection to save to`로 먼저 고르게 한다. 서재에 컬렉션이 하나도 없으면 컬렉션 없이 저장한다. [결정]
  - AC: 본 컬렉션이 없으면 `/save`가 아무것도 만들지 않고 needsCollection을 알리고, 고른 컬렉션을 보내면 거기 저장한다. 컬렉션 밖으로 옮기는 요청은 거절한다. (verify)
- 학교 구독으로 열리는 사이트에서 동작해야 한다: ACM, IEEE Xplore, ScienceDirect, Taylor & Francis, Springer, arXiv, OpenReview, NeurIPS, ACL, ICLR, CVF, PMLR. [결정]
  이유: v1.0.0 배포 조건이 이 사이트들의 저장 시험이었다.
- OpenReview 논문은 채택됐을 때만 학회 논문으로, 학회 이름과 함께. [미확인]
- AC: 메타태그가 있는 페이지를 저장하고 PDF를 받으면 논문과 PDF가 workspace 안에 생긴다. (verify)
- AC: 사이트별 저장 시험. (수동, checks/manual.md)

## 이미 있는 논문

- 팝업에 [Cancel] [Move here] [Add as reference]가 있고 기본은 Add as reference. [결정]
- Move here 아래에 바뀌는 자리를 한 줄로 보인다(예: `archive → RL-temp`, PDF가 없고 여러 컬렉션이면 `+ RL-temp`). [결정]
- 정해진 컬렉션이 없으면 고르기 전까지 Move here와 Add as reference를 끈다. [결정]
- 이미 그 컬렉션에 있으면 두 버튼 모두 꺼진다. Allow references가 꺼져 있으면 Add as reference가 꺼진다. [결정]
- 문구(정민이 고름): `Turn on Allow references in Settings.` / `Added to “X” (reference).` [결정]
- AC: 위 버튼 상태 규칙. (`node --test Extension/tests`)
- AC: 이미 있는 논문을 다시 저장하면 앱이 existing으로 알린다. 참조 넣기는 `Added to “X” (reference).`, 이미 있으면 바꾸지 않음, Allow references가 꺼져 있으면 `Turn on Allow references in Settings.`. (verify)

## DBLP·OpenReview 조회 대행

- DBLP와 OpenReview가 앱의 요청을 막아서 확장이 대신 조회한다. 그래서 DBLP 확인 중에는 크롬을 켜 둬야 한다. [미확인]
