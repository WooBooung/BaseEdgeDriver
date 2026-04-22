# EdgeBridge Base Driver

> LAN의 **EdgeBridge** / **AndroidEdgeBridge** 와 통신하는 최소 SmartThings Edge 드라이버 샘플입니다.
> 오픈 HTTP API를 SmartThings "Thing"으로 감싸고 싶을 때 시작점 템플릿으로 사용하세요.
>
> **한 줄 요약:** SmartThings에서 **LAN 연결 디바이스(LAN-connected device)** Thing을 만들기
> 위한 Edge 드라이버 템플릿입니다.

[← English README](README.md)

## 이 프로젝트는 무엇인가요

이 드라이버는 단 하나의 목적을 위해 존재합니다 — **임의의 오픈 HTTP API를 SmartThings 디바이스로
만들고 싶은 개발자가 쉽게 시작할 수 있는 베이스를 제공하는 것**입니다.

SmartThings 허브는 인터넷 API를 직접 호출할 수 없기 때문에, 보통 LAN에 작은 프록시(EdgeBridge)를
두고 드라이버가 그곳을 거쳐 호출하는 패턴을 사용합니다. 이런 드라이버를 만들 때마다 매번 똑같은
보일러플레이트 — mDNS 검색, cosock 기반 HTTP, redirect 등록, onboarding 카드 — 를 다시 작성해야
하는데요. 이 레포는 그 부분만 떼어내어 약 11개의 소스 파일로 압축해 한 자리에서 모두 읽을 수 있게
정리한 것입니다.

Fork 한 뒤 데모용 `ping` / `forward` 호출을 본인 서비스 호출로 바꾸시면, LAN 프록시 기반의 Thing이
바로 동작합니다.

SmartThings 공식 문서로는 잘 드러나지 않는 두 가지 패턴도 함께 시연합니다.

1. 단일 트리거로 **setup → main 프로파일 전환**.
2. 허브 재시작에도 **사용자에게 보이는 URL은 항상 동일**하게 유지 (브리지의 redirect API 활용).

## 데모 영상

[![EdgeBridge Base 데모](https://img.youtube.com/vi/p-HuHYnDc-c/0.jpg)](https://www.youtube.com/watch?v=p-HuHYnDc-c)

▶ <https://www.youtube.com/watch?v=p-HuHYnDc-c>

## 동작 흐름 (end-to-end)

드라이버는 **두 단계 프로파일**로 동작합니다. 데모 페이지의 버튼 하나로 1단계에서 2단계로
전환됩니다.

### 1단계 — Setup 프로파일 (onboarding)

SmartThings 앱에서 디바이스를 추가하면 처음에는 이 단계에서 시작합니다.

1. 드라이버가 LAN에서 `_edgebridge._tcp` (mDNS) 를 검색합니다. 발견되면 `bridge_ip:bridge_port`
   를 캐싱하고, `http://<bridge>:<port>/sample` 형식의 안정 redirect 를 등록합니다 (허브 내장
   HTTP 서버는 동적 포트라 redirect 로 안정화합니다).
2. setup 카드에 다음 정보가 표시됩니다.
   - 발견된 브리지 주소 (또는 "not found" 메시지 + 수동 IP/Port preference)
   - 안정 redirect URL 로 연결되는 클릭 가능한 링크
3. 링크를 탭하시면 브라우저에서 데모 페이지(드라이버 내장 HTTP 서버가 제공)가 열립니다.
   자세한 내용은 ["데모 페이지 구성"](#데모-페이지-구성) 섹션을 참고하세요.
4. 샘플 토큰을 입력(선택 사항)하시고 **Complete Setup** 을 클릭하시면, 드라이버가 토큰을
   저장하고 `main` 프로파일로 교체합니다. setup 카드는 사라집니다.

### 2단계 — Main 프로파일 (running)

같은 디바이스, 다른 프로파일입니다. 이제 다음과 같은 기능을 사용하실 수 있습니다.

- **Momentary 푸시 버튼** — 탭하면 브리지로 `ping` 을 호출합니다.
- **Switch** (읽기 전용 상태 표시):
  - **on** = 마지막 ping 성공 (브리지 alive)
  - **off** = 마지막 ping 실패 (timeout / refused / non-200)
- **healthCheck** 가 동일한 online / offline 상태를 미러링합니다.
- **Add New Device** preference — ON 으로 토글하시면 같은 허브에 새 setup 프로파일 디바이스
  하나가 추가로 생성됩니다 (브리지 하나로 여러 드라이버를 호스팅할 수 있습니다). 엣지 가드
  덕분에 드라이버 재시작이나 무관한 preference 편집으로는 의도치 않게 추가 생성되지 않습니다.

### 왜 이런 구조인가요

- 대부분의 LAN 브리지 드라이버는 다음 흐름을 따릅니다: 검색 → auth/config (token) → 실행.
- 두 프로파일 패턴은 onboarding UX 를 운영 드라이버에서 분리합니다. 쓸데없는 capability 가
  남지 않고, setup 카드가 평소에 거슬리지 않습니다.
- Momentary 버튼 + 읽기 전용 switch 조합은 "트리거 발사 → 결과 확인" 을 깔끔하게 보여주는
  방식입니다 (writable switch 를 잘못 사용할 우려가 없습니다).

momentary 핸들러 안의 `ping` 호출 자리를 본인의 API 호출로 교체하시면, LAN 제어 디바이스가
완성됩니다.

## "Bridge alive" 판정 기준

`src/bridge_api.lua` 의 `ping()` 함수는 다음 두 조건을 **모두** 만족할 때만 성공으로 판정합니다.

1. 약 10초 이내 TCP connect 성공
2. HTTP status 200

응답 body 는 의도적으로 검증하지 않습니다. Todd Austin 님의 원조 EdgeBridge 는 빈 body 를
응답하고, AndroidEdgeBridge 는 JSON payload 를 응답하는데, 두 경우 모두 alive 로 간주합니다.
body 가 JSON 이면 wrapper 가 파싱해서 호출 측에 넘기므로 어느 브리지인지 구분할 수 있지만
(`detect_variant` 참고), 비어 있거나 JSON 이 아니어도 문제되지 않습니다.

그 외 결과(timeout, refused, 5xx)는 모두 `nil + reason` 을 반환합니다. 이 경우 switch 는 `off`,
healthCheck 는 `offline` 으로 표시됩니다.

## 데모 페이지 구성

self-contained HTML 한 페이지입니다 (vanilla JS, inline CSS, 외부 의존성 없음). 드라이버 내장
HTTP 서버가 서빙하며, 브리지의 안정 redirect 를 통해 접근합니다.

| 섹션 | 동작 |
|---|---|
| **Header** | 자동 발견된 `bridge_ip:bridge_port` 를 표시합니다. |
| **EN / KO 언어 탭** | vanilla JS show/hide 로 구현한 i18n 패턴입니다. 라이브러리나 빌드 단계가 필요 없으며, 그대로 복사해 본인 드라이버에 적용하실 수 있습니다. |
| **토큰 입력 + Complete Setup** | 입력칸 1개와 버튼 1개로 구성됩니다. 샘플 토큰을 입력(선택 사항, UTF-8 / 한글 / 이모지 모두 가능)하시고 버튼을 누르면 한 번에 토큰 저장과 `setup` → `main` 프로파일 전환이 완료됩니다. 저장된 값은 마스킹되어 표시됩니다 (`****<마지막 4자>`). |
| **DEMO ONLY 경고** | LAN 의 누구나 볼 수 있으니 실제 자격증명은 입력하지 마시라는 안내입니다. |

페이지는 의도적으로 최소한의 형태(입력칸 1개 + 버튼 1개)로 유지했습니다. 더 복잡한 브리지
호출(ping / forward / callback)은 `src/bridge_api.lua` 의 wrapper 함수로 정리해두었으니 본인
드라이버에 복사해서 사용하시면 됩니다.

## 크레딧

- **EdgeBridge** by **Todd Austin** — <https://github.com/toddaustin07/edgebridge>
  이 드라이버가 타겟하는 upstream LAN 프록시입니다. 브리지 컨셉과 HTTP API 설계는 모두 그분의
  공로입니다.
- **AndroidEdgeBridge** — [Booung](https://github.com/Booung) 이 만든 Android 재구현으로,
  다음 기능이 추가되었습니다.
  - mDNS 자동 광고 (`_edgebridge._tcp`)
  - 이름 키 기반 영속 callback 저장
  - Play Store: *준비 중 — 출시 시 링크 추가 예정*

원조 기능만 필요하시면 Todd 님의 EdgeBridge 를 가리키시고, 자동 발견과 callback 기능이
필요하시면 AndroidEdgeBridge 를 가리키시면 됩니다.

## 클론 없이 바로 사용해보기 (배포된 드라이버 사용)

빌드나 클론 없이 동작만 확인하고 싶으시면, 아래 공유 테스트 채널에 허브를 등록하시고
**EdgeBridge Base** 드라이버를 설치하시면 됩니다.

**채널 초대 링크:** <https://bestow-regional.api.smartthings.com/invite/kVln61v16l49>

1. SmartThings 허브를 보유한 계정으로 위 초대 링크를 여세요.
2. 초대를 수락하시고 등록할 허브를 선택하세요.
3. SmartThings → 채널 페이지 → **EdgeBridge Base** 드라이버를 설치하세요.
4. SmartThings 앱 → 디바이스 추가 → *주변 기기 검색* → 드라이버가 "Edge Bridge Base" 디바이스
   를 생성합니다. 탭하시면 setup 카드가 표시됩니다.

> ⚠ **네트워크 조건:** 데모 HTML 페이지는 드라이버가 허브 내부에서 띄우는 HTTP 서버로 서빙되므로
> **SmartThings 허브와 같은 LAN 에 있는 기기에서만** 접근 가능합니다. 허브와 같은 Wi-Fi 에
> 연결된 폰이나 노트북에서 링크를 여세요. 셀룰러 / VPN / 다른 서브넷에서는 접근되지 않습니다.

같은 LAN 에 Todd Austin 님의 **EdgeBridge** 또는 **AndroidEdgeBridge** 중 하나가 떠 있어야
드라이버가 통신할 브리지가 생깁니다. 자세한 내용은 [크레딧](#크레딧) 섹션을 참고하세요.

## Quick start (직접 빌드)

```bash
git clone https://github.com/WooBooung/EdgeBridgeBaseDriver
cd EdgeBridgeBaseDriver
smartthings edge:drivers:package . --channel <your-test-channel> --hub <your-hub>
```

이후 SmartThings 앱에서 디바이스 추가 → "주변 기기 검색" 으로 새 드라이버가 잡히면, 새
디바이스를 탭하시면 setup 카드와 브리지 링크가 표시됩니다.

링크에서 데모 페이지를 여시고 **Complete Setup** 을 클릭하시면 main 프로파일로 전환됩니다
(momentary 와 switch capability 가 나타납니다).

## 사용된 EdgeBridge API

| Endpoint | 용도 | Todd's EdgeBridge | AndroidEdgeBridge |
|---|---|:---:|:---:|
| `POST /api/ping` | health check | ✅ | ✅ |
| `GET /api/forward?url=<target>` | `<target>` 으로 요청 프록시 | ✅ | ✅ |
| `POST /api/redirect?path=<p>&target=<url>` | `<bridge>:<port><p>` → `<url>` 매핑 | ✅ | ✅ |
| `POST /api/callback?name=<key>` | `<key>` 아래 값 저장 | ❌ | ✅ |
| `GET /api/callback/<key>` | 값 읽기 | ❌ | ✅ |

**callback** 엔드포인트는 **AndroidEdgeBridge 전용** 추가 기능입니다. `src/bridge_api.lua` 의
`register_callback` / `read_callback` wrapper 가 원조 EdgeBridge 에서는 `not_supported` 를
반환하므로, 호출 측에서 런타임에 감지해 분기 처리하시면 됩니다.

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
    ├── profile_switcher.lua                    # 1회성 setup → main 전환
    ├── setup_server.lua                        # 허브 내장 HTTP 서버 (데모 페이지 서빙)
    ├── setup_html.lua                          # 데모 페이지 (EN/KO + 토큰 입력 + Complete Setup)
    └── emitters.lua                            # setupCard HTML emitter
```

profile YAML 두 개 모두 inline `deviceConfig:` 블록을 포함하므로, `smartthings edge:drivers:package`
한 번이면 배포가 완료됩니다. 별도 등록 단계가 필요하지 않습니다.

## License

Apache License 2.0 — [LICENSE](LICENSE) 파일을 참고하세요.
