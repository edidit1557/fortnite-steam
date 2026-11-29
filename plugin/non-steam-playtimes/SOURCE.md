# 출처

이 폴더는 Millennium 플러그인 **Non-Steam Playtimes** 수정본입니다.

- 원본: https://github.com/k0d13/steam-non-steam-playtimes
- 제작자: k0d13
- 원본 버전: 2.0.3 (commit f2c14ecbc0cfcdff6bba5f1d703231ec6037588f)
- Millennium 플러그인 페이지: https://steambrew.app/plugin/02bed50d10a8
- 라이선스: 원본 저장소에 라이선스 파일이 없습니다. 모든 권리는 원 제작자에게 있습니다.

## 바꾼 점

- .millennium/Dist/index.js: 게임을 바꿔 볼 때 이전 게임의 플레이 시간·최근 플레이 표시가 남지 않도록 고쳤습니다.
- .millennium/Dist/index.js: 플레이 시간 아이콘을 지금 Steam이 쓰는 시계 아이콘으로 바꿨습니다(원본은 예전 Steam 아이콘).
- 자동 업데이트로 수정 내용이 덮어써지지 않도록 Millennium 이 업데이트를 확인할 때 쓰는 metadata.json 을 넣지 않았습니다.
- 개인 기록(sessions.json)은 넣지 않았습니다. 플레이 시간 기록은 설치한 PC 에서 새로 쌓입니다.

원본으로 되돌리거나 새 버전을 받으려면 Millennium 에서 Non-Steam Playtimes 를 다시 설치하세요.
