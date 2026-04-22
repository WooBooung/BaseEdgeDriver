# EdgeBridge Base Driver

> LAN의 **EdgeBridge** / **AndroidEdgeBridge** 와 통신하는 최소 SmartThings Edge 드라이버 샘플.
> 오픈 HTTP API를 SmartThings "Thing"으로 감쌀 때 시작점 템플릿으로 써.
>
> **한 줄 요약:** SmartThings에서 **LAN 연결 디바이스 (LAN-connected device)** Thing을 만들기
> 위한 Edge 드라이버 템플릿.

[← English README](README.md)

## 이게 뭐야

이 드라이버는 단 하나의 목적을 위해 존재해 — **임의의 오픈 HTTP API를 SmartThings 디바이스로
만들고 싶은 개발자가 쉽게 시작할 수 있는 베이스 제공**. SmartThings 허브는 인터넷 API를 직접
호출할 수 없어서, 보통 LAN에 작은 프록시(EdgeBridge)를 두고 드라이버가 그걸 거쳐서 호출하는
패턴을 써. 이런 드라이버를 만들 때마다 매번 똑같은 보일러플레이트 — mDNS 검색, cosock 기반
HTTP, redirect 등록, onboarding 카드 — 를 다시 짜게 되거든. 이 레포는 그걸 ~11개 소스 파일로
줄여서 한 자리에서 다 읽을 수 있게 해놨어.

Fork 해서 데모 `ping`/`forward` 호출 자리에 너의 실제 서비스 호출을 끼우면, LAN 프록시 기반의
Thing이 동작하는 구조 끝.

SmartThings 공식 문서로는 잘 안 보이는 두 가지 패턴도 같이 시연해:

1. preference 토글 하나로 **setup → main 프로파일 전환**.
2. 허브 재시작에도 **사용자에게 보이는 URL은 항상 동일**하게 유지 (브리지의 redirect API 활용).

## 데모 영상

[![EdgeBridge Base 데모](https://img.youtube.com/vi/p-HuHYnDc-c/0.jpg)](https://www.youtube.com/watch?v=p-HuHYnDc-c)

▶ <https://www.youtube.com/watch?v=p-HuHYnDc-c>

## 동작 흐름 (end-to-end)

드라이버는 **두 단계 프로파일**로 동작해. 데모 페이지의 버튼 하나가 1단계 → 2단계 전환을
일으켜.

### 1단계 — Setup 프로파일 (onboarding)

SmartThings 앱에서 디바이스를 추가하면 처음엔 여기 들어와.

1. 드라이버가 LAN에서 `_edgebridge._tcp` (mDNS) 검색. 발견 시 → `bridge_ip:bridge_port` 캐싱 +
   `http://<bridge>:<port>/sample` 형식의 안정 redirect 등록 (허브 내장 HTTP 서버는
   동적 포트라서 redirect로 안정화).
2. setup 카드에 표시:
   - 발견된 브리지 주소 (or "not found" + 수동 IP/Port preference)
   - 안정 redirect URL로 가는 클릭 링크
3. 링크 탭 → 브라우저에서 데모 페이지 (드라이버 내장 HTTP 서버 제공). 자세한 내용은
   ["데모 페이지 구성"](#데모-페이지-구성) 참고.
4. 샘플 토큰 입력 (선택) → **Complete Setup** 클릭. 드라이버가 토큰을 저장하고 `main`
   프로파일로 교체. setup 카드 사라짐.

### 2단계 — Main 프로파일 (running)

같은 디바이스, 다른 프로파일. 이제 다음이 보임:

- **Momentary 푸시 버튼** — 탭하면 브리지에 `ping` 호출.
- **Switch** (읽기 전용 상태 표시):
  - **on** = 마지막 ping 성공 (브리지 alive)
  - **off** = 마지막 ping 실패 (timeout / refused / non-200 / JSON 파싱 실패 / `bridgeVersion`
    필드 없음)
- **healthCheck** 가 동일한 online/offline 상태 미러링.
- **Add New Device** preference — ON 토글하면 같은 허브에 새 setup 프로파일 디바이스 1개 추가
  생성 (브리지 하나로 여러 드라이버 호스팅 가능). 엣지-가드 덕분에 드라이버 재시작이나 무관한
  preference 편집으로는 의도치 않게 추가 생성되지 않음.

### 왜 이런 구조?

- 대부분의 LAN 브리지 드라이버는: 검색 → auth/config (token) → 실행. 이 흐름이 표준.
- 두 프로파일 패턴은 onboarding UX를 운영 드라이버에서 분리. 쓸데없는 capability 안 남고,
  setup 카드가 평소에 거슬리지 않음.
- Momentary 버튼 + 읽기 전용 switch 조합은 "트리거 발사 → 결과 확인" 을 깔끔하게 보여주는
  방법 (writable switch를 잘못 쓰지 않아도 됨).

momentary 핸들러 안의 `ping` 호출 자리를 너의 API 호출로 교체하면, LAN 제어 디바이스 완성.

## "Bridge alive" 판정 기준

`src/bridge_api.lua`의 `ping()` 함수는 다음을 **모두** 만족할 때만 성공으로 본다:

1. ~10초 이내 TCP connect 성공
2. HTTP status 200
3. 응답 body가 JSON 파싱 성공
4. 응답 JSON에 `bridgeVersion` 필드 존재

그 외 결과 (timeout, refused, 5xx, 깨진 body) 는 모두 `nil + reason` 반환 → switch는 `off` →
healthCheck는 `offline`.

## 데모 페이지 구성

self-contained HTML 한 페이지 (vanilla JS, inline CSS, 외부 의존성 0). 드라이버 내장 HTTP
서버가 서빙하고, 브리지의 안정 redirect를 통해 접근.

| 섹션 | 동작 |
|---|---|
| **Header** | 자동 발견된 `bridge_ip:bridge_port` 표시. |
| **EN / KO 언어 탭** | vanilla JS show/hide 로 만든 i18n 패턴. 라이브러리/빌드 단계 0. 그대로 복사해서 자기 드라이버에 쓸 수 있음. |
| **토큰 입력 + Complete Setup** | 입력칸 1개, 버튼 1개. 샘플 토큰을 입력하고 (선택, UTF-8 / 한글 / 이모지 가능) 버튼을 누르면 한 번에 토큰 저장 + `setup` → `main` 프로파일 전환. 저장된 값은 마스킹 표시 (`****<마지막 4자>`). |
| **DEMO ONLY 경고** | LAN의 누구나 볼 수 있으니 실제 자격증명 입력 금지. |

페이지는 의도적으로 최소한으로 유지 — 입력칸 1개 + 버튼 1개. 더 복잡한 브리지 호출
(ping / forward / callback) 은 `src/bridge_api.lua` 의 wrapper 함수로 두었으니 자기 드라이버에
복사해서 쓰면 돼.

## 크레딧

- **EdgeBridge** by **Todd Austin** — <https://github.com/toddaustin07/edgebridge>
  이 드라이버가 타겟하는 upstream LAN 프록시. 브리지 컨셉과 HTTP API 설계 모두 그의 공.
- **AndroidEdgeBridge** — [Booung](https://github.com/Booung) 이 만든 Android 재구현. 추가 기능:
  - mDNS 자동 광고 (`_edgebridge._tcp`)
  - 이름 키 기반 영속 callback 저장
  - Play Store: *준비 중 — 출시 시 링크 추가*

원조 기능만 필요하면 Todd의 EdgeBridge로 가리키고, 자동 발견 + callback이 필요하면 AEB로
가리키면 돼.

## 클론 안 하고 바로 써보기 (배포된 드라이버 사용)

빌드/클론 없이 그냥 *동작만* 보고 싶으면, 아래 공유 테스트 채널에 허브 등록하고 **EdgeBridge
Base** 드라이버 설치하면 돼:

**채널 초대 링크:** <https://bestow-regional.api.smartthings.com/invite/kVln61v16l49>

1. SmartThings 허브를 가진 계정으로 위 초대 링크 열기.
2. 초대 수락 후 등록할 허브 선택.
3. SmartThings → 채널 페이지 → **EdgeBridge Base** 라는 이름의 드라이버 설치.
4. SmartThings 앱 → 디바이스 추가 → *주변 기기 검색* → 드라이버가 "Edge Bridge Base"
   디바이스 생성. 탭하면 setup 카드 표시.

> ⚠ **네트워크 조건:** 데모 HTML 페이지는 드라이버가 허브 안에서 띄우는 HTTP 서버로 서빙돼서
> **SmartThings 허브와 같은 LAN에 있는 기기에서만** 접근 가능. 허브와 같은 Wi-Fi에 연결된
> 폰/노트북에서 링크 열어. 셀룰러 / VPN / 다른 서브넷에서는 접근 안 됨.

같은 LAN에 Todd Austin의 **EdgeBridge** 나 **AndroidEdgeBridge** 중 하나가 떠 있어야 드라이버가
대화할 브리지가 있음. [크레딧](#크레딧) 섹션 참고.

## Quick start (직접 빌드)

```bash
git clone https://github.com/WooBooung/EdgeBridgeBaseDriver
cd EdgeBridgeBaseDriver
smartthings edge:drivers:package . --channel <your-test-channel> --hub <your-hub>
```

SmartThings 앱에서: 디바이스 추가 → "주변 기기 검색" 으로 새 드라이버 잡힘 → 새 디바이스 탭 →
setup 카드 + 브리지 링크 표시.

링크에서 데모 페이지 열고 **Complete Setup** 클릭. main 프로파일로 전환 (momentary + switch
capability 등장).

## 사용된 EdgeBridge API

| Endpoint | 용도 | Todd's EdgeBridge | AndroidEdgeBridge |
|---|---|:---:|:---:|
| `POST /api/ping` | health check | ✅ | ✅ |
| `GET /api/forward?url=<target>` | `<target>` 으로 요청 프록시 | ✅ | ✅ |
| `POST /api/redirect?path=<p>&target=<url>` | `<bridge>:<port><p>` → `<url>` 매핑 | ✅ | ✅ |
| `POST /api/callback?name=<key>` | `<key>` 아래 값 저장 | ❌ | ✅ |
| `GET /api/callback/<key>` | 읽기 | ❌ | ✅ |

**callback** 엔드포인트는 **AndroidEdgeBridge 전용** 추가 기능. `src/bridge_api.lua` 의
`register_callback` / `read_callback` wrapper 가 원조 EdgeBridge에서는 `not_supported` 를
반환하므로 호출 측에서 런타임에 감지해 분기 처리하면 돼.

## 프로젝트 구조

```
EdgeBridgeBaseDriver/
├── config.yml                                  # packageKey: edgebridge-base
├── fingerprints.yml                            # 빈 파일 (discovery 기반)
├── profiles/
│   ├── setup.yaml                              # 1단계 — onboarding (setupCard)
│   └── main.yaml                               # 2단계 — momentary + switch + addNewDevice pref
├── capabilities/
│   └── samplecircle50208.setupCard.json        # 공개 custom capability 재사용
└── src/
    ├── init.lua                                # lifecycle, 글루, capability handlers
    ├── discovery.lua                           # 초기 디바이스 + add_setup_device
    ├── mdns.lua                                # _edgebridge._tcp 검색
    ├── http_client.lua                         # cosock 기반 미니 HTTP/1.0
    ├── bridge_api.lua                          # ping / forward / redirect / callback wrapper (참고용)
    ├── profile_switcher.lua                    # 1회성 setup -> main 전환
    ├── setup_server.lua                        # 허브 내장 HTTP 서버 (데모 페이지 서빙)
    ├── setup_html.lua                          # 데모 페이지 (EN/KO + 토큰 입력 + Complete Setup)
    └── emitters.lua                            # setupCard HTML emitter
```

profile YAML 두 개 모두 inline `deviceConfig:` 블록 포함 → `smartthings edge:drivers:package`
한 번이면 배포 끝, 별도 등록 단계 없음.

## 어디부터 읽으면 좋아?

1. **`src/bridge_api.lua`** — EdgeBridge HTTP wrapper. 자기 드라이버에 그대로 복사해 가져가.
2. **`src/mdns.lua`** — `st.mdns` 통한 `_edgebridge._tcp` 검색.
3. **`src/profile_switcher.lua`** — 라이프사이클 중간에 프로파일 깔끔히 갈아치우는 엣지-가드 패턴.
4. **`src/setup_html.lua`** — EN/KO i18n 패턴 + 인터랙티브 데모 페이지.

## License

Apache License 2.0 — [LICENSE](LICENSE) 참고.
