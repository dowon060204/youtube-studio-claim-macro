# YouTube Studio 소유권 주장 자동 정리 매크로

YouTube Studio의 **채널 콘텐츠**에서 `수익 창출 요건을 충족하지 않음`(소유권 주장) 영상을 하나씩 열어 자동으로 아래 작업을 반복하는 도구입니다.

## 동작 순서
1. 영상 목록에서 `수익 창출 요건을 충족하지 않음` 행의 영상 편집 페이지 진입
2. 왼쪽 메뉴 **소유권 주장**(`/claims`) 이동
3. 이미 `동영상 편집 진행 중...`인 경우 건너뛰기
4. 활성화된 **조치 취하기** → **곡 삭제** → **계속** 클릭
5. 가능하면 **곡 삭제** 선택 후 **저장**, 불가능하면 **소유권 주장이 제기된 세그먼트에서 모든 사운드 음소거** 선택 후 **저장**
6. `변경사항이 영구적으로 적용된다는 사실을 이해하였습니다.` 체크 → **변경사항 확인** 클릭
7. **채널 콘텐츠**로 복귀 후 다음 영상 및 다음 페이지 반복

## 사용 방법

### 1) 실행 파일 (Windows, `.exe`)
1. Releases에서 `yt-claim-macro.exe`를 내려받습니다.
2. 브라우저에서 YouTube Studio `채널 콘텐츠` 페이지를 열고 원하는 필터(예: `광고 수익 창출: 수익 미창출`)를 적용합니다.
3. `yt-claim-macro.exe`를 실행하고 **[시작 (백그라운드)]**를 누릅니다.
   - Windows UI Automation(`InvokePattern`, `TogglePattern`)으로 동작해 마우스 커서와 키보드 입력을 빼앗지 않습니다.
   - Chrome 자체 동작상 `InvokePattern` 호출 시 순간적인 포커스 전환이 발생할 수 있어 직전 전면 창으로 자동 복원하는 가드가 포함되어 있습니다.
   - 모든 UIA 탐색은 `studio.youtube.com` 웹 문서(`ControlType.Document`) 내부로 제한됩니다.

### 2) 브라우저 JS 스크립트 (포커스 0% 완전 무간섭)
1. YouTube Studio `채널 콘텐츠` 페이지에서 `F12` → **Console**을 엽니다.
2. `youtube-studio-claim-macro.js` 내용을 붙여넣고 `Enter`를 누릅니다. (또는 Tampermonkey 유저스크립트로 등록)
3. 화면 우측 상단에 표시되는 패널에서 **[시작]** / **[중지]**로 제어합니다.

## 주의 사항
- 한 영상에 소유권 주장이 여러 건 있는 경우, YouTube Studio가 한 번에 1건씩만 편집(`동영상 편집 진행 중...`)을 허용하므로 편집이 완료된 뒤 다시 실행하면 남은 주장을 이어서 처리합니다.
- **변경사항 확인은 영구적**이며 실행취소할 수 없습니다. 사용 전 원하는 필터가 정확히 걸려 있는지 확인하세요.
- YouTube Studio의 한국어 UI 문구를 기준으로 동작합니다.

## 직접 빌드
```powershell
pyinstaller --onefile --noconsole --name "yt-claim-macro" `
  --add-data "yt_claim_worker.ps1;." `
  --add-data "youtube-studio-claim-macro.js;." `
  yt_claim_macro_launcher.py
```

## 파일 구성
- `yt_claim_macro_launcher.py`: tkinter GUI 런처
- `yt_claim_worker.ps1`: Windows UI Automation 백그라운드 워커
- `youtube-studio-claim-macro.js`: 브라우저 콘솔 / Tampermonkey용 스크립트

## 라이선스
[Pensil License 1.1](LICENSE)
