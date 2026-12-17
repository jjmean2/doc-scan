import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

// MARK: - Options

/// 릴리스할 때 git 태그(v<버전>)와 함께 올린다.
let docScanVersion = "0.2.0"

enum Mode: String { case color, enhance, bw }

struct Options {
    var inputs: [String] = []
    var output: String?
    var mode: Mode = .enhance
    var corners: [CGPoint]?   // 좌상단 원점 픽셀 좌표, TL, TR, BR, BL
    var verbose = false
}

func stderr(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

func usage() -> Never {
    stderr("""
    usage: doc-scan <input...> -o <output> [--mode color|enhance|bw] [--corners x1,y1,...,x4,y4] [-v]
           doc-scan --version

      -o, --output  .pdf          모든 입력을 PDF 하나로 (입력 순서 = 페이지 순서)
                    .png / .jpg   입력이 하나일 때 이미지로
                    그 외          폴더로 보고 입력마다 <이름>.png 저장
      --mode        color   원근 보정만
                    enhance 그림자 제거·대비 보정 (기본값)
                    bw      흑백 이진화
      --corners     자동 검출 대신 꼭짓점 지정. 좌상단 원점 픽셀 좌표, TL,TR,BR,BL 순서 (입력 1개일 때만)
      -v            검출된 꼭짓점 출력
      --version     버전 출력
    """)
    exit(2)
}

func fail(_ msg: String) -> Never {
    stderr("error: \(msg)")
    exit(1)
}

func parseArgs() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    while !args.isEmpty {
        let a = args.removeFirst()
        switch a {
        case "-o", "--output":
            guard !args.isEmpty else { usage() }
            o.output = args.removeFirst()
        case "--mode":
            guard !args.isEmpty, let m = Mode(rawValue: args.removeFirst()) else { usage() }
            o.mode = m
        case "--corners":
            guard !args.isEmpty else { usage() }
            let nums = args.removeFirst()
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard nums.count == 8 else { fail("--corners에는 숫자 8개가 필요합니다") }
            o.corners = stride(from: 0, to: 8, by: 2).map { CGPoint(x: nums[$0], y: nums[$0 + 1]) }
        case "-v", "--verbose":
            o.verbose = true
        case "-h", "--help":
            usage()
        case "--version":
            print("doc-scan \(docScanVersion)")
            exit(0)
        default:
            if a.hasPrefix("-") { usage() }
            o.inputs.append(a)
        }
    }
    if o.inputs.isEmpty || o.output == nil { usage() }
    if o.corners != nil && o.inputs.count > 1 { fail("--corners는 입력이 하나일 때만 쓸 수 있습니다") }
    return o
}

// MARK: - Geometry

/// Core Image 좌표계(좌하단 원점) 픽셀 좌표
struct Quad { var tl, tr, br, bl: CGPoint }

func loadImage(_ path: String) -> CIImage {
    let url = URL(fileURLWithPath: path)
    // EXIF 회전을 적용해서 "보이는 그대로"의 방향으로 읽는다 (HEIC 포함)
    guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
        fail("이미지를 읽을 수 없습니다: \(path)")
    }
    return img.transformed(by: CGAffineTransform(translationX: -img.extent.origin.x,
                                                 y: -img.extent.origin.y))
}

/// 1순위: ML 기반 문서 세그멘테이션, 2순위: 고전적 사각형 검출
func detect(_ image: CIImage) -> Quad? {
    let w = image.extent.width, h = image.extent.height
    let handler = VNImageRequestHandler(ciImage: image, options: [:])

    func toPixels(_ o: VNRectangleObservation) -> Quad {
        func p(_ n: CGPoint) -> CGPoint { CGPoint(x: n.x * w, y: n.y * h) }
        return Quad(tl: p(o.topLeft), tr: p(o.topRight), br: p(o.bottomRight), bl: p(o.bottomLeft))
    }

    let seg = VNDetectDocumentSegmentationRequest()
    if (try? handler.perform([seg])) != nil, let r = seg.results?.first {
        return toPixels(r)
    }

    let rect = VNDetectRectanglesRequest()
    rect.minimumAspectRatio = 0.3
    rect.maximumAspectRatio = 1.0
    rect.minimumSize = 0.3
    rect.quadratureTolerance = 30
    rect.maximumObservations = 1
    if (try? handler.perform([rect])) != nil, let r = rect.results?.first {
        return toPixels(r)
    }
    return nil
}

// MARK: - Processing

func process(_ image: CIImage, quad: Quad, mode: Mode) -> CIImage {
    let pc = CIFilter.perspectiveCorrection()
    pc.inputImage = image
    pc.topLeft = quad.tl
    pc.topRight = quad.tr
    pc.bottomRight = quad.br
    pc.bottomLeft = quad.bl
    guard var out = pc.outputImage else { fail("원근 보정 실패") }

    func enhance(_ img: CIImage) -> CIImage {
        let e = CIFilter.documentEnhancer()
        e.inputImage = img
        e.amount = 1.0
        return e.outputImage ?? img
    }

    switch mode {
    case .color:
        break
    case .enhance:
        out = enhance(out)
    case .bw:
        let g = CIFilter.colorControls()
        g.inputImage = out
        g.saturation = 0
        out = enhance(g.outputImage ?? out)
        let t = CIFilter.colorThresholdOtsu()
        t.inputImage = out
        out = t.outputImage ?? out
    }
    return out.transformed(by: CGAffineTransform(translationX: -out.extent.origin.x,
                                                 y: -out.extent.origin.y))
}

// MARK: - Output

let ciContext = CIContext()

func render(_ img: CIImage) -> CGImage {
    guard let cg = ciContext.createCGImage(img, from: img.extent) else { fail("렌더링 실패") }
    return cg
}

func writeImage(_ cg: CGImage, to url: URL) {
    let ext = url.pathExtension.lowercased()
    let type: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        fail("파일을 쓸 수 없습니다: \(url.path)")
    }
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fail("파일을 쓸 수 없습니다: \(url.path)") }
}

/// 긴 변을 842pt(A4 높이)로 맞춘 페이지. 픽셀 데이터는 원본 해상도 그대로 들어간다.
func pdfPage(_ cg: CGImage) -> PDFPage {
    let w = CGFloat(cg.width), h = CGFloat(cg.height)
    let scale = 842 / max(w, h)
    let ns = NSImage(cgImage: cg, size: NSSize(width: w * scale, height: h * scale))
    guard let page = PDFPage(image: ns) else { fail("PDF 페이지 생성 실패") }
    return page
}

// MARK: - Main

let opts = parseArgs()
let outURL = URL(fileURLWithPath: opts.output!)
let outExt = outURL.pathExtension.lowercased()

var results: [(path: String, image: CGImage)] = []

for path in opts.inputs {
    let img = loadImage(path)
    let h = img.extent.height
    let quad: Quad

    if let c = opts.corners {
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: h - p.y) }
        quad = Quad(tl: flip(c[0]), tr: flip(c[1]), br: flip(c[2]), bl: flip(c[3]))
    } else if let q = detect(img) {
        quad = q
    } else {
        stderr("warning: \(path): 문서를 찾지 못해 원본 전체를 사용합니다")
        let e = img.extent
        quad = Quad(tl: CGPoint(x: 0, y: e.height), tr: CGPoint(x: e.width, y: e.height),
                    br: CGPoint(x: e.width, y: 0), bl: .zero)
    }

    if opts.verbose {
        // --corners에 그대로 넣을 수 있는 형식(좌상단 원점)으로 출력
        let pts = [quad.tl, quad.tr, quad.br, quad.bl]
            .map { "\(Int($0.x.rounded())),\(Int((h - $0.y).rounded()))" }
            .joined(separator: ",")
        print("\(path): \(pts)")
    }

    results.append((path, render(process(img, quad: quad, mode: opts.mode))))
}

switch outExt {
case "pdf":
    let doc = PDFDocument()
    for (i, r) in results.enumerated() {
        doc.insert(pdfPage(r.image), at: i)
    }
    guard doc.write(to: outURL) else { fail("PDF를 쓸 수 없습니다: \(outURL.path)") }
case "png", "jpg", "jpeg":
    guard results.count == 1 else { fail("입력이 여러 개면 .pdf나 폴더로 출력하세요") }
    writeImage(results[0].image, to: outURL)
default:
    do {
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
    } catch {
        fail("폴더를 만들 수 없습니다: \(outURL.path)")
    }
    for r in results {
        let name = URL(fileURLWithPath: r.path).deletingPathExtension().lastPathComponent + ".png"
        writeImage(r.image, to: outURL.appendingPathComponent(name))
    }
}
