// Prints the text visible in each screenshot, so the build log shows what the phone showed.
import Foundation
import ImageIO
import Vision
for f in CommandLine.arguments.dropFirst() {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: f) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { continue }
    let r = VNRecognizeTextRequest()
    r.recognitionLevel = .fast
    r.usesCPUOnly = true
    do { try VNImageRequestHandler(cgImage: i).perform([r]) } catch { print(error) }
    let t = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    print("\((f as NSString).lastPathComponent) \(i.width)x\(i.height): \(t.joined(separator: " | ").prefix(420))")
}
