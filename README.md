# doc-scan

문서를 찍은 사진을 스캔한 것처럼 만들어 주는 macOS CLI. 의존성 없이 Apple 프레임워크만 사용한다.

- 문서 검출: Vision `VNDetectDocumentSegmentationRequest`(ML). 실패하면 `VNDetectRectanglesRequest`로 다시 시도
- 원근 보정: Core Image `CIPerspectiveCorrection`
- 스캔 느낌 보정: `CIDocumentEnhancer`(그림자 제거·대비), 흑백 모드는 `CIColorThresholdOtsu`까지 적용

요구 사항: macOS 13 이상, Xcode 또는 Command Line Tools(Swift 5.9 이상)

## 설치

```sh
brew install jjmean2/tap/doc-scan
```

## 소스에서 빌드

```sh
swift build -c release
cp .build/release/doc-scan /usr/local/bin/   # 또는 ~/bin 등 PATH 위의 아무 곳
```

## 사용법

```sh
doc-scan photo.heic -o out.png                 # 기본: enhance
doc-scan p1.jpg p2.jpg p3.jpg -o doc.pdf       # 여러 장을 PDF 하나로
doc-scan *.heic -o scanned/ --mode bw          # 폴더로, 흑백
doc-scan photo.jpg -o out.png -v               # 검출된 꼭짓점 출력
doc-scan photo.jpg -o out.png --corners 120,80,1900,60,1980,2700,90,2750   # 꼭짓점 직접 지정
doc-scan --version
```

`-v`가 출력하는 좌표는 `--corners`에 그대로 넣을 수 있는 형식(좌상단 원점, TL,TR,BR,BL)이다. 자동 검출이 살짝 어긋났을 때 그 값을 고쳐서 다시 실행하면 된다.

## 남은 일 / 아이디어

- 아직 실제 Mac에서 빌드·테스트하지 않은 초기 버전이다
- PDF 페이지 크기는 긴 변 842pt에 맞추고 픽셀은 원본 해상도 그대로 넣는다. 용량이 크면 JPEG 재압축이나 축소 옵션 추가
- 검출 결과를 원본 위에 그려 보는 `--debug` 출력
- 검출이 실패하면 지금은 원본 전체를 쓴다. `--strict`로 실패 처리하는 옵션
