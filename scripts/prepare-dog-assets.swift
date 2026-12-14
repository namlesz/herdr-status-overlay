// Cuts the green-screen dog sheets in Art/dog into transparent mascot frames.
// Usage, from the repository root: swift scripts/prepare-dog-assets.swift [--check]
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = Array(CommandLine.arguments.dropFirst())
let checking = arguments == ["--check"]
if !arguments.isEmpty && !checking { fail("usage: swift scripts/prepare-dog-assets.swift [--check]") }

let cell = 512
let canvas = 512
let padding = 16
let output = URL(fileURLWithPath: "Sources/OverlayApp/Resources/Dog")
let sheets = URL(fileURLWithPath: "Art/dog")

/// Each sequence shares a crop box so motion between its 2×2 cells survives the cut.
var groups: [(sheet: String, frames: [(name: String, column: Int, row: Int)])] = []
for activity in ["run", "sniff", "splash", "dig", "tug", "roll", "fetch", "blocked", "flip"] {
    let frames: [(name: String, column: Int, row: Int)] = (0..<4).map { index in
        let name = activity == "blocked" && index == 0 ? "blocked" : "\(activity)-\(index)"
        return (name, index % 2, index / 2)
    }
    groups.append((activity + "-sheet", frames))
}
groups += [
    ("states-sheet", [("sleeping", 0, 0)]),
    ("states-sheet", [("unavailable", 1, 0)]),
    ("states-sheet", [("celebrating", 0, 1)]),
    ("states-sheet", [("standing", 1, 1)]),
]

let pairGroups: [(sheet: String, frames: [(name: String, column: Int, row: Int)])] =
    ["chase", "tug", "fetch", "wrestle", "hop", "dig", "splash", "steal", "enter", "exit"].map { activity in
        ("pair-\(activity)-sheet", (0..<4).map { ("pair-\(activity)-\($0)", $0 % 2, $0 / 2) })
    }

struct Box {
    var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
    var isEmpty: Bool { minX > maxX || minY > maxY }
    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }
    mutating func add(_ x: Int, _ y: Int) {
        minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
    }
    mutating func add(_ other: Box) {
        guard !other.isEmpty else { return }
        add(other.minX, other.minY); add(other.maxX, other.maxY)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func rgba(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return bytes
}

func load(_ name: String) -> CGImage {
    let url = sheets.appendingPathComponent(name + ".png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read \(url.path)") }
    guard image.width == cell * 2, image.height == cell * 2 else { fail("\(name) is not 1024×1024") }
    return image
}

/// Premultiplied RGBA cell with green keyed out (feathered) and green spill removed. Rows run top-down.
func key(_ sheet: [UInt8], sheetName: String, column: Int, row: Int, xOffset: Int = 0) -> (pixels: [UInt8], box: Box) {
    var pixels = [UInt8](repeating: 0, count: cell * cell * 4)
    var box = Box()
    let sheetWidth = cell * 2
    for y in 0..<cell {
        for x in 0..<cell {
            let srcX = column * cell + xOffset + x
            if srcX < 0 || srcX >= sheetWidth { continue }
            let source = ((row * cell + y) * sheetWidth + srcX) * 4
            let r = Int(sheet[source]), g = Int(sheet[source + 1]), b = Int(sheet[source + 2])
            let greenness = g - max(r, b)
            var alpha = 1 - Double(greenness - 12) / Double(70 - 12)
            alpha = min(1, max(0, alpha))
            // A few pixels at the cell edge are never part of the dog.
            if x < 4 || y < 4 || x >= cell - 4 || y >= cell - 4 { alpha = 0 }
            guard alpha > 0 else { continue }
            let despilled = min(g, max(r, b))
            let target = (y * cell + x) * 4
            pixels[target] = UInt8(Double(r) * alpha)
            pixels[target + 1] = UInt8(Double(despilled) * alpha)
            pixels[target + 2] = UInt8(Double(b) * alpha)
            pixels[target + 3] = UInt8(alpha * 255)
            if alpha > 0.125 { box.add(x, y) }
        }
    }
    if box.isEmpty { fail("empty sprite cell in \(sheetName).png (column \(column), row \(row))") }
    return (pixels, box)
}

func image(_ pixels: [UInt8], width: Int, height: Int) -> CGImage {
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

func context(width: Int, height: Int) -> CGContext {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

func write(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("cannot write \(url.path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(url.path)") }
}

func opaqueStats(_ pixels: [UInt8]) -> (area: Double, cx: Double, cy: Double, box: Box) {
    opaqueStatsInRegion(pixels)
}

func opaqueStatsInRegion(_ pixels: [UInt8], xMin: Int = 0, xMax: Int = canvas,
                         yMin: Int = 0, yMax: Int = canvas) -> (area: Double, cx: Double, cy: Double, box: Box) {
    var sumX = 0.0, sumY = 0.0, area = 0.0
    var box = Box()
    for y in max(0, yMin)..<min(canvas, yMax) {
        for x in max(0, xMin)..<min(canvas, xMax) {
            let a = Double(pixels[(y * canvas + x) * 4 + 3]) / 255.0
            if a > 0.15 {
                area += a
                sumX += Double(x) * a
                sumY += Double(y) * a
                box.add(x, y)
            }
        }
    }
    return (area, sumX / max(1, area), sumY / max(1, area), box)
}

func alignRegionBottom(_ img: CGImage, to targetBottom: Int, xMin: Int = 0, xMax: Int = canvas,
                       targetCx: Double? = nil) -> CGImage {
    let st = opaqueStatsInRegion(rgba(img), xMin: xMin, xMax: xMax)
    guard !st.box.isEmpty else { return img }
    let dx = targetCx.map { $0 - st.cx } ?? 0
    let dy = Double(targetBottom - st.box.maxY)
    return transformClamped(img, scale: 1.0, dx: dx, dyTopDown: dy)
}

func hindPawsAnchorMap(_ pixels: [UInt8], yMin: Int, leftMaxX: Int = 185, rightMinX: Int = 360) -> [Float] {
    var m = [Float](repeating: 0, count: canvas * canvas)
    for y in yMin..<canvas {
        for x in 0..<canvas {
            if x >= leftMaxX && x < rightMinX { continue }
            let p = (y * canvas + x) * 4
            let a = Float(pixels[p + 3]) / 255.0
            if a > 0.2 { m[y * canvas + x] = a }
        }
    }
    return m
}

func visibleBox(_ pixels: [UInt8], width: Int, height: Int) -> Box {
    var box = Box()
    for y in 0..<height {
        for x in 0..<width {
            if pixels[(y * width + x) * 4 + 3] > 0 { box.add(x, y) }
        }
    }
    return box
}

/// Draw `src` scaled around canvas center and shifted by `(dx, dyTopDown)`, clamping inside a transparent margin.
func transformClamped(_ src: CGImage, scale: Double = 1.0, dx: Double = 0, dyTopDown: Double = 0, margin: Int = 6) -> CGImage {
    let srcBox = visibleBox(rgba(src), width: src.width, height: src.height)
    guard srcBox.minX <= srcBox.maxX else { return src }

    let maxSpan = Double(canvas - margin * 2)
    let fitScale = min(scale, maxSpan / Double(max(1, srcBox.width)), maxSpan / Double(max(1, srcBox.height)))
    let w = Double(src.width) * fitScale
    let h = Double(src.height) * fitScale

    var clampedDx = dx
    var clampedDy = dyTopDown
    let baseOx = Double(canvas) / 2.0 - w / 2.0
    let baseTop = Double(canvas) / 2.0 - h / 2.0

    let minX = baseOx + clampedDx + Double(srcBox.minX) * fitScale
    let maxX = baseOx + clampedDx + Double(srcBox.maxX) * fitScale
    if minX < Double(margin) { clampedDx += Double(margin) - minX }
    else if maxX > Double(canvas - 1 - margin) { clampedDx += Double(canvas - 1 - margin) - maxX }

    let minY = baseTop + clampedDy + Double(srcBox.minY) * fitScale
    let maxY = baseTop + clampedDy + Double(srcBox.maxY) * fitScale
    if minY < Double(margin) { clampedDy += Double(margin) - minY }
    else if maxY > Double(canvas - 1 - margin) { clampedDy += Double(canvas - 1 - margin) - maxY }

    let ox = baseOx + clampedDx
    let oy = Double(canvas) / 2.0 - h / 2.0 - clampedDy
    let final = context(width: canvas, height: canvas)
    final.draw(src, in: CGRect(x: ox, y: oy, width: w, height: h))
    return final.makeImage()!
}

/// 2D correlation lock aligning a stationary anchor feature (dirt mound, pool, planted paws) onto `ref`.
/// Uses a fast 4× coarse pass followed by a 1px refinement pass so `swift prepare-dog-assets.swift --check` stays snappy.
func lockAnchor(candidate: CGImage, to refMap: [Float], yStart: Int, yEnd: Int,
                featureMap: ([UInt8]) -> [Float]) -> CGImage {
    let candMap = featureMap(rgba(candidate))
    func scoreAt(_ dx: Int, _ dy: Int, strideStep: Int) -> Float {
        var score: Float = 0
        for y in stride(from: yStart, to: yEnd, by: strideStep) {
            let sy = y - dy
            if sy < yStart || sy >= canvas { continue }
            let row = y * canvas, srow = sy * canvas
            for x in stride(from: 10, to: canvas - 10, by: strideStep) {
                let sx = x - dx
                if sx < 0 || sx >= canvas { continue }
                let rv = refMap[row + x]
                if rv > 0 { score += rv * candMap[srow + sx] }
            }
        }
        return score
    }
    func isBetter(_ s: Float, _ dx: Int, _ dy: Int, than bestScore: Float, _ bestDx: Int, _ bestDy: Int) -> Bool {
        if s > bestScore { return true }
        guard s > 0 && s == bestScore else { return false }
        return dx * dx + dy * dy < bestDx * bestDx + bestDy * bestDy
    }
    var bestScore: Float = 0
    var bestDx = 0, bestDy = 0
    for dy in stride(from: -36, through: 36, by: 4) {
        for dx in stride(from: -36, through: 36, by: 4) {
            let s = scoreAt(dx, dy, strideStep: 4)
            if isBetter(s, dx, dy, than: bestScore, bestDx, bestDy) {
                bestScore = s; bestDx = dx; bestDy = dy
            }
        }
    }
    guard bestScore > 0 else { return candidate }
    let cDx = bestDx, cDy = bestDy
    bestScore = 0
    bestDx = 0; bestDy = 0
    for dy in (cDy - 3)...(cDy + 3) {
        for dx in (cDx - 3)...(cDx + 3) {
            let s = scoreAt(dx, dy, strideStep: 3)
            if isBetter(s, dx, dy, than: bestScore, bestDx, bestDy) {
                bestScore = s; bestDx = dx; bestDy = dy
            }
        }
    }
    guard bestScore > 0, bestDx != 0 || bestDy != 0 else { return candidate }
    return transformClamped(candidate, scale: 1.0, dx: Double(bestDx), dyTopDown: Double(bestDy))
}

func digAnchorMap(_ pixels: [UInt8]) -> [Float] {
    var m = [Float](repeating: 0, count: canvas * canvas)
    for y in 350..<canvas {
        for x in 0..<canvas {
            let p = (y * canvas + x) * 4
            let a = Float(pixels[p + 3]) / 255.0
            if a < 0.2 { continue }
            let r = Float(pixels[p]) / 255.0
            let b = Float(pixels[p + 2]) / 255.0
            if x < 280 && (r - b) > 0.14 && r < 0.78 { m[y * canvas + x] = 2.0 * a }
            else if x > 330 && y > 380 { m[y * canvas + x] = 1.0 * a }
        }
    }
    return m
}

func splashAnchorMap(_ pixels: [UInt8]) -> [Float] {
    var m = [Float](repeating: 0, count: canvas * canvas)
    for y in 260..<canvas {
        for x in 0..<canvas {
            let p = (y * canvas + x) * 4
            let a = Float(pixels[p + 3]) / 255.0
            if a < 0.2 { continue }
            let r = Float(pixels[p]) / 255.0
            let b = Float(pixels[p + 2]) / 255.0
            if (b - r) > 0.12 { m[y * canvas + x] = 2.0 * a }
        }
    }
    return m
}

func pairDigAnchorMap(_ pixels: [UInt8]) -> [Float] {
    var m = [Float](repeating: 0, count: canvas * canvas)
    for y in 330..<canvas {
        for x in 0..<canvas {
            let p = (y * canvas + x) * 4
            let a = Float(pixels[p + 3]) / 255.0
            if a < 0.2 { continue }
            let r = Float(pixels[p]) / 255.0
            let b = Float(pixels[p + 2]) / 255.0
            if (r - b) > 0.14 && r < 0.78 { m[y * canvas + x] = 2.0 * a }
            else if y > 380 { m[y * canvas + x] = 1.0 * a }
        }
    }
    return m
}

func pawsAnchorMap(_ pixels: [UInt8], yMin: Int, xMax: Int = canvas) -> [Float] {
    var m = [Float](repeating: 0, count: canvas * canvas)
    for y in yMin..<canvas {
        for x in 0..<xMax {
            let p = (y * canvas + x) * 4
            let a = Float(pixels[p + 3]) / 255.0
            if a > 0.2 { m[y * canvas + x] = a }
        }
    }
    return m
}

// Key every base cell first: one scale for all solo frames keeps the dog the same size in every mood.
let loaded = Dictionary(uniqueKeysWithValues: Set(groups.map(\.sheet)).map { ($0, rgba(load($0))) })
let keyed = groups.map { group in group.frames.map { key(loaded[group.sheet]!, sheetName: group.sheet, column: $0.column, row: $0.row) } }
let unions = keyed.map { frames in frames.dropFirst().reduce(into: frames[0].box) { $0.add($1.box) } }
let largest = unions.map { max($0.width, $0.height) }.max()!
let scale = Double(canvas - padding * 2) / Double(largest)

var frameMap: [String: CGImage] = [:]
var frameOrder: [String] = []
func store(_ name: String, _ img: CGImage) {
    if frameMap[name] == nil { frameOrder.append(name) }
    frameMap[name] = img
}

for (index, group) in groups.enumerated() {
    let union = unions[index]
    let drawnWidth = Double(cell) * scale
    let originX = Double(canvas) / 2 - (Double(union.minX) + Double(union.width) / 2) * scale
    let originY = Double(padding) - Double(cell - 1 - union.maxY) * scale
    for (frame, keyedCell) in zip(group.frames, keyed[index]) {
        let target = context(width: canvas, height: canvas)
        target.draw(image(keyedCell.pixels, width: cell, height: cell),
                    in: CGRect(x: originX, y: originY, width: drawnWidth, height: drawnWidth))
        store(frame.name, target.makeImage()!)
    }
}

// Extra reaction & solo poses (pet-2 reuses the third sitting frame already in petting-sheet).
let simpleAdditions: [(String, [(String, Int, Int)])] = [
    ("petting-sheet", [("pet-0", 0, 0), ("pet-1", 1, 0), ("pet-2", 0, 1)]),
    ("reaction-poses-sheet", [("pointing", 1, 0)]),
    ("reaction-poses-sheet", [("sleepy-peek", 0, 1)]),
    ("ball-sheet", [("holding-ball", 1, 0)]),
]
for (sheet, cells) in simpleAdditions {
    let source = rgba(load(sheet))
    let cellsKeyed = cells.map { key(source, sheetName: sheet, column: $0.1, row: $0.2) }
    let union = cellsKeyed.dropFirst().reduce(into: cellsKeyed[0].box) { $0.add($1.box) }
    for (cellInfo, keyedCell) in zip(cells, cellsKeyed) {
        let target = context(width: canvas, height: canvas)
        target.draw(image(keyedCell.pixels, width: cell, height: cell), in: CGRect(
            x: Double(canvas) / 2 - (Double(union.minX) + Double(union.width) / 2) * scale,
            y: Double(padding) - Double(cell - 1 - union.maxY) * scale,
            width: Double(cell) * scale, height: Double(cell) * scale))
        store(cellInfo.0, target.makeImage()!)
    }
}

// 1. RUN: Match scale of new run-inbetweens to run-0..3 and align all 8 gallop poses along a gentle arc.
do {
    let oldRunNames = ["run-0", "run-1", "run-2", "run-3"]
    let oldStats = oldRunNames.map { opaqueStats(rgba(frameMap[$0]!)) }
    let targetArea = oldStats.map(\.area).reduce(0, +) / Double(oldStats.count)
    let targetCy = oldStats.map(\.cy).reduce(0, +) / Double(oldStats.count)

    let midSource = rgba(load("run-inbetweens-sheet"))
    let midCells = (0..<4).map { key(midSource, sheetName: "run-inbetweens-sheet", column: $0 % 2, row: $0 / 2) }
    let midRaw = midCells.map { image($0.pixels, width: cell, height: cell) }
    let avgMidArea = midCells.map { opaqueStats($0.pixels).area }.reduce(0, +) / 4.0
    let midBoost = sqrt(targetArea / avgMidArea)

    let arcOffsets: [(name: String, img: CGImage, scaleBoost: Double, arcDy: Double)] = [
        ("run-0",     frameMap["run-0"]!, 1.0,      -7.0),
        ("run-mid-0", midRaw[0],          midBoost, +2.0),
        ("run-2",     frameMap["run-2"]!, 1.0,      +7.0),
        ("run-mid-1", midRaw[1],          midBoost, +1.0),
        ("run-1",     frameMap["run-1"]!, 1.0,      -6.0),
        ("run-3",     frameMap["run-3"]!, 1.0,      +1.0),
        ("run-mid-2", midRaw[2],          midBoost, +7.0),
        ("run-mid-3", midRaw[3],          midBoost, -3.0),
    ]
    for item in arcOffsets {
        let pre = item.scaleBoost == 1.0 ? item.img : transformClamped(item.img, scale: item.scaleBoost)
        let st = opaqueStats(rgba(pre))
        let aligned = transformClamped(pre, scale: 1.0, dx: 256.0 - st.cx, dyTopDown: (targetCy + item.arcDy) - st.cy)
        store(item.name, aligned)
    }
}

// Helper to cut a 2x2 extra sheet at global solo scale before anchor-locking.
func cutExtraSheet(_ sheet: String) -> [CGImage] {
    let source = rgba(load(sheet))
    return (0..<4).map { idx in
        let k = key(source, sheetName: sheet, column: idx % 2, row: idx / 2)
        return transformClamped(image(k.pixels, width: cell, height: cell), scale: scale)
    }
}

// 2. DIG: Ground-lock all 16 dig frames (dig-0..3 + extra a/b/c) to dig-0's dirt mound & hind paws.
do {
    let digRef = digAnchorMap(rgba(frameMap["dig-0"]!))
    for i in 1..<4 {
        let name = "dig-\(i)"
        store(name, lockAnchor(candidate: frameMap[name]!, to: digRef, yStart: 355, yEnd: 495, featureMap: digAnchorMap))
    }
    for (tag, sheet) in [("a", "dig-extra-a-sheet"), ("b", "dig-extra-b-sheet"), ("c", "dig-extra-c-sheet")] {
        for (idx, img) in cutExtraSheet(sheet).enumerated() {
            let locked = lockAnchor(candidate: img, to: digRef, yStart: 355, yEnd: 495, featureMap: digAnchorMap)
            store("dig-\(tag)\(idx)", locked)
        }
    }
}

// 3. SPLASH: Lock blue kiddie pool across all 8 splash frames.
do {
    let splashRef = splashAnchorMap(rgba(frameMap["splash-0"]!))
    for i in 1..<4 {
        let name = "splash-\(i)"
        store(name, lockAnchor(candidate: frameMap[name]!, to: splashRef, yStart: 265, yEnd: 495, featureMap: splashAnchorMap))
    }
    for (idx, img) in cutExtraSheet("splash-extra-sheet").enumerated() {
        let locked = lockAnchor(candidate: img, to: splashRef, yStart: 265, yEnd: 495, featureMap: splashAnchorMap)
        store("splash-mid-\(idx)", locked)
    }
}

// 4. TUG: Lock planted paws across all 8 tug frames.
do {
    let tugMap: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 365) }
    let tugRef = tugMap(rgba(frameMap["tug-0"]!))
    for i in 1..<4 {
        let name = "tug-\(i)"
        store(name, lockAnchor(candidate: frameMap[name]!, to: tugRef, yStart: 365, yEnd: 495, featureMap: tugMap))
    }
    for (idx, img) in cutExtraSheet("tug-extra-sheet").enumerated() {
        let locked = lockAnchor(candidate: img, to: tugRef, yStart: 365, yEnd: 495, featureMap: tugMap)
        store("tug-mid-\(idx)", locked)
    }
}

// 5. SNIFF: Lock hind paws & baseline across all 8 sniff frames.
do {
    let sniffMap: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 375, xMax: 290) }
    let sniffRef = sniffMap(rgba(frameMap["sniff-0"]!))
    for i in 1..<4 {
        let name = "sniff-\(i)"
        store(name, lockAnchor(candidate: frameMap[name]!, to: sniffRef, yStart: 375, yEnd: 495, featureMap: sniffMap))
    }
    for (idx, img) in cutExtraSheet("sniff-extra-sheet").enumerated() {
        let locked = lockAnchor(candidate: img, to: sniffRef, yStart: 375, yEnd: 495, featureMap: sniffMap)
        store("sniff-mid-\(idx)", locked)
    }
}

// 6. ROLL: Center horizontally and align cleanly on a consistent bottom baseline across all 8 roll frames.
do {
    let refStats = opaqueStats(rgba(frameMap["roll-0"]!))
    let targetBottom = refStats.box.maxY
    for i in 0..<4 {
        let name = "roll-\(i)"
        let st = opaqueStats(rgba(frameMap[name]!))
        store(name, transformClamped(frameMap[name]!, scale: 1.0,
                                     dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
    }
    for (idx, img) in cutExtraSheet("roll-extra-sheet").enumerated() {
        let st = opaqueStats(rgba(img))
        store("roll-mid-\(idx)", transformClamped(img, scale: 1.0,
                                                  dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
    }
}

// 7. FETCH: Match scale and align all 12 fetch frames (base + extra a/b) on a shared ground baseline.
do {
    let baseNames = (0..<4).map { "fetch-\($0)" }
    let baseStats = baseNames.map { opaqueStats(rgba(frameMap[$0]!)) }
    let targetArea = baseStats.map(\.area).reduce(0, +) / Double(baseStats.count)
    let targetBottom = baseStats[3].box.maxY

    for (name, st) in zip(baseNames, baseStats) {
        store(name, transformClamped(frameMap[name]!, scale: 1.0,
                                     dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
    }
    for (tag, sheet) in [("a", "fetch-extra-a-sheet"), ("b", "fetch-extra-b-sheet")] {
        let raw = cutExtraSheet(sheet)
        let avgArea = raw.map { opaqueStats(rgba($0)).area }.reduce(0, +) / Double(raw.count)
        let boost = min(1.12, max(0.88, sqrt(targetArea / max(1, avgArea))))
        for (idx, img) in raw.enumerated() {
            let scaled = abs(boost - 1.0) < 0.015 ? img : transformClamped(img, scale: boost)
            let st = opaqueStats(rgba(scaled))
            store("fetch-\(tag)\(idx)", transformClamped(scaled, scale: 1.0,
                                                         dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
        }
    }
}

// 8. FLIP: Match scale of flip-extra-sheet and place all 8 somersault frames along a clean jump arc.
do {
    let baseNames = (0..<4).map { "flip-\($0)" }
    let baseStats = baseNames.map { opaqueStats(rgba(frameMap[$0]!)) }
    let targetArea = baseStats.map(\.area).reduce(0, +) / Double(baseStats.count)
    let groundBottom = baseStats[3].box.maxY
    let groundCy = baseStats[3].cy

    let rawMid = cutExtraSheet("flip-extra-sheet")
    let avgMidArea = rawMid.map { opaqueStats(rgba($0)).area }.reduce(0, +) / Double(rawMid.count)
    let boost = min(1.12, max(0.88, sqrt(targetArea / max(1, avgMidArea))))
    let scaledMid = rawMid.map { abs(boost - 1.0) < 0.015 ? $0 : transformClamped($0, scale: boost) }

    // Grounded start/end frames sit on the shared baseline; airborne somersault frames arc smoothly above it.
    let grounded: [(String, CGImage)] = [
        ("flip-0", frameMap["flip-0"]!),
        ("flip-mid-3", scaledMid[3]),
        ("flip-3", frameMap["flip-3"]!),
    ]
    for (name, img) in grounded {
        let st = opaqueStats(rgba(img))
        store(name, transformClamped(img, scale: 1.0,
                                     dx: 256.0 - st.cx, dyTopDown: Double(groundBottom - st.box.maxY)))
    }
    let airborne: [(String, CGImage, Double)] = [
        ("flip-mid-0", scaledMid[0],       -22.0),
        ("flip-1",     frameMap["flip-1"]!, -44.0),
        ("flip-mid-1", scaledMid[1],       -56.0),
        ("flip-2",     frameMap["flip-2"]!, -52.0),
        ("flip-mid-2", scaledMid[2],       -26.0),
    ]
    for (name, img, liftDy) in airborne {
        let st = opaqueStats(rgba(img))
        store(name, transformClamped(img, scale: 1.0,
                                     dx: 256.0 - st.cx, dyTopDown: (groundCy + liftDy) - st.cy))
    }
}

// 9. BLOCKED: Anchor planted hind paws across blocked + extra half-blink & clean tail-wag frames.
do {
    let refImg = frameMap["blocked"]!
    let refAll = opaqueStats(rgba(refImg))
    let targetBottom = refAll.box.maxY
    let map: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 365, xMax: 420) }
    let ref = map(rgba(refImg))
    for i in 1..<4 {
        let name = "blocked-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom, targetCx: refAll.cx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 365, yEnd: 498, featureMap: map)
        store(name, alignRegionBottom(locked, to: targetBottom))
    }
    let rawMid = cutExtraSheet("blocked-extra-sheet")
    let avgMidArea = rawMid.map { opaqueStats(rgba($0)).area }.reduce(0, +) / Double(rawMid.count)
    let boost = min(1.08, max(0.92, sqrt(refAll.area / max(1, avgMidArea))))
    for (idx, img) in rawMid.enumerated() {
        let scaled = abs(boost - 1.0) < 0.015 ? img : transformClamped(img, scale: boost)
        let pre = alignRegionBottom(scaled, to: targetBottom, targetCx: refAll.cx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 365, yEnd: 498, featureMap: map)
        store("blocked-mid-\(idx)", alignRegionBottom(locked, to: targetBottom))
    }
}

// Pair scenes use their own shared scale; extra sheets and anchor-locking match the base pair scale.
let pairLoaded = Dictionary(uniqueKeysWithValues: Set(pairGroups.map(\.sheet)).map { ($0, rgba(load($0))) })
let pairKeyed = pairGroups.map { group in
    group.frames.map { frame in
        // Cell (0, 1) of pair-exit-sheet extends 10 px past x=512 into the green gap (x=523..538) before cell (1, 1).
        let xOffset = (group.sheet == "pair-exit-sheet" && frame.column == 0 && frame.row == 1) ? 20 : 0
        return key(pairLoaded[group.sheet]!, sheetName: group.sheet, column: frame.column, row: frame.row, xOffset: xOffset)
    }
}
let pairUnions = pairKeyed.map { cells in cells.dropFirst().reduce(into: cells[0].box) { $0.add($1.box) } }
let pairLargest = pairUnions.map { max($0.width, $0.height) }.max()!
let pairScale = Double(canvas - padding * 2) / Double(pairLargest)
for (index, group) in pairGroups.enumerated() {
    let union = pairUnions[index]
    let drawnWidth = Double(cell) * pairScale
    let originX = Double(canvas) / 2 - (Double(union.minX) + Double(union.width) / 2) * pairScale
    let originY = Double(padding) - Double(cell - 1 - union.maxY) * pairScale
    for (frame, keyedCell) in zip(group.frames, pairKeyed[index]) {
        let target = context(width: canvas, height: canvas)
        target.draw(image(keyedCell.pixels, width: cell, height: cell),
                    in: CGRect(x: originX, y: originY, width: drawnWidth, height: drawnWidth))
        store(frame.name, target.makeImage()!)
    }
}

func cutExtraPairCells(_ sheet: String, cells: [(Int, Int)] = [(0, 0), (1, 0), (0, 1), (1, 1)],
                       xOffsets: [Int]? = nil,
                       matchBaseNames: [String]? = nil,
                       scaleRegionRef: (image: CGImage, xMax: Int)? = nil) -> [CGImage] {
    let source = rgba(load(sheet))
    let raw = cells.enumerated().map { idx, cellPos -> CGImage in
        let xOffset = xOffsets?[idx] ?? 0
        let k = key(source, sheetName: sheet, column: cellPos.0, row: cellPos.1, xOffset: xOffset)
        return transformClamped(image(k.pixels, width: cell, height: cell), scale: pairScale)
    }
    if let ref = scaleRegionRef {
        let refArea = opaqueStatsInRegion(rgba(ref.image), xMax: ref.xMax).area
        return raw.map { img in
            let cellArea = opaqueStatsInRegion(rgba(img), xMax: ref.xMax).area
            let boost = min(1.12, max(0.88, sqrt(refArea / max(1, cellArea))))
            return abs(boost - 1.0) < 0.015 ? img : transformClamped(img, scale: boost)
        }
    }
    guard let matchBaseNames, !matchBaseNames.isEmpty else { return raw }
    let baseArea = matchBaseNames.map { opaqueStats(rgba(frameMap[$0]!)).area }.reduce(0, +) / Double(matchBaseNames.count)
    let avgArea = raw.map { opaqueStats(rgba($0)).area }.reduce(0, +) / Double(raw.count)
    let boost = min(1.12, max(0.88, sqrt(baseArea / max(1, avgArea))))
    return raw.map { abs(boost - 1.0) < 0.015 ? $0 : transformClamped($0, scale: boost) }
}

// Pair 1. PAIR-CHASE: Align all 8 dynamic gallop frames along a smooth horizontal center & bounding arc.
do {
    let baseNames = (0..<4).map { "pair-chase-\($0)" }
    let baseStats = baseNames.map { opaqueStats(rgba(frameMap[$0]!)) }
    let targetCy = baseStats.map(\.cy).reduce(0, +) / Double(baseStats.count)
    let mids = cutExtraPairCells("pair-chase-extra-sheet", matchBaseNames: baseNames)
    let arcOffsets: [(String, CGImage, Double)] = [
        ("pair-chase-0",     frameMap["pair-chase-0"]!, -8.0),
        ("pair-chase-mid-0", mids[0],                   -2.0),
        ("pair-chase-1",     frameMap["pair-chase-1"]!, +4.0),
        ("pair-chase-mid-1", mids[1],                   +7.0),
        ("pair-chase-2",     frameMap["pair-chase-2"]!, +6.0),
        ("pair-chase-mid-2", mids[2],                   +2.0),
        ("pair-chase-3",     frameMap["pair-chase-3"]!, -2.0),
        ("pair-chase-mid-3", mids[3],                   -6.0),
    ]
    for (name, img, dy) in arcOffsets {
        let st = opaqueStats(rgba(img))
        store(name, transformClamped(img, scale: 1.0, dx: 256.0 - st.cx, dyTopDown: (targetCy + dy) - st.cy))
    }
}

// Pair 2. PAIR-TUG: Pre-align all 8 frames to a shared ground line and lock stationary hind paws (zero vertical jump).
do {
    let baseNames = (0..<4).map { "pair-tug-\($0)" }
    let refSt = opaqueStats(rgba(frameMap["pair-tug-0"]!))
    let targetBottom = refSt.box.maxY
    let map: ([UInt8]) -> [Float] = { hindPawsAnchorMap($0, yMin: 380, leftMaxX: 185, rightMinX: 365) }
    let refImg = alignRegionBottom(frameMap["pair-tug-0"]!, to: targetBottom, targetCx: 256.0)
    store("pair-tug-0", refImg)
    let ref = map(rgba(refImg))
    for i in 1..<4 {
        let name = "pair-tug-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom, targetCx: 256.0)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 380, yEnd: 495, featureMap: map)
        store(name, alignRegionBottom(locked, to: targetBottom))
    }
    for (idx, img) in cutExtraPairCells("pair-tug-extra-sheet", matchBaseNames: baseNames).enumerated() {
        let pre = alignRegionBottom(img, to: targetBottom, targetCx: 256.0)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 380, yEnd: 495, featureMap: map)
        store("pair-tug-mid-\(idx)", alignRegionBottom(locked, to: targetBottom))
    }
}

// Pair 3. PAIR-FETCH: Anchor all 8 dynamic ball-toss & leap frames strictly to the left cream dog's planted hind paws.
do {
    let baseNames = (0..<4).map { "pair-fetch-\($0)" }
    let refSt = opaqueStatsInRegion(rgba(frameMap["pair-fetch-0"]!), xMax: 165)
    let targetBottom = max(476, refSt.box.maxY)
    let map: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 350, xMax: 165) }
    let refImg = alignRegionBottom(frameMap["pair-fetch-0"]!, to: targetBottom, xMax: 165)
    store("pair-fetch-0", refImg)
    let ref = map(rgba(refImg))
    let refLeftCx = opaqueStatsInRegion(rgba(refImg), xMax: 165, yMin: 350).cx
    for i in 1..<4 {
        let name = "pair-fetch-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom, xMax: 165, targetCx: refLeftCx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 350, yEnd: 495, featureMap: map)
        store(name, alignRegionBottom(locked, to: targetBottom, xMax: 165))
    }
    for (idx, img) in cutExtraPairCells("pair-fetch-extra-sheet", matchBaseNames: baseNames).enumerated() {
        let pre = alignRegionBottom(img, to: targetBottom, xMax: 165, targetCx: refLeftCx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 350, yEnd: 495, featureMap: map)
        store("pair-fetch-mid-\(idx)", alignRegionBottom(locked, to: targetBottom, xMax: 165))
    }
}

func clearLowerLeftBleed(_ img: CGImage, xCut: Int, yStart: Int) -> CGImage {
    var pixels = rgba(img)
    for y in max(0, yStart)..<img.height {
        for x in 0..<min(xCut, img.width) {
            let p = (y * img.width + x) * 4
            pixels[p] = 0; pixels[p + 1] = 0; pixels[p + 2] = 0; pixels[p + 3] = 0
        }
    }
    return image(pixels, width: img.width, height: img.height)
}

// Pair 4. PAIR-WRESTLE: Normalize cell 0's slightly larger scale to match cells 1..3, then anchor all 8 frames to left hind paws.
// Keep targetBottom at 460 so low front/belly-roll paws stay well above the 6 px bottom margin and never clamp the anchor.
do {
    let normalizedBaseNames = ["pair-wrestle-1", "pair-wrestle-2", "pair-wrestle-3"]
    let otherAvgArea = normalizedBaseNames.map { opaqueStats(rgba(frameMap[$0]!)).area }.reduce(0, +) / 3.0
    let w0Area = opaqueStats(rgba(frameMap["pair-wrestle-0"]!)).area
    let w0Boost = min(1.0, max(0.86, sqrt(otherAvgArea / max(1, w0Area))))
    let scaled0 = abs(w0Boost - 1.0) < 0.02 ? frameMap["pair-wrestle-0"]! : transformClamped(frameMap["pair-wrestle-0"]!, scale: w0Boost)

    let targetBottom = 460
    let map: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 340, xMax: 165) }
    let refImg = alignRegionBottom(scaled0, to: targetBottom, xMax: 165)
    store("pair-wrestle-0", refImg)
    let ref = map(rgba(refImg))
    let refLeftCx = opaqueStatsInRegion(rgba(refImg), xMax: 165, yMin: 340).cx
    for i in 1..<4 {
        let name = "pair-wrestle-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom, xMax: 165, targetCx: refLeftCx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 340, yEnd: 495, featureMap: map)
        store(name, alignRegionBottom(locked, to: targetBottom, xMax: 165))
    }
    for (idx, img) in cutExtraPairCells("pair-wrestle-extra-sheet", matchBaseNames: normalizedBaseNames).enumerated() {
        let pre = alignRegionBottom(img, to: targetBottom, xMax: 165, targetCx: refLeftCx)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 340, yEnd: 495, featureMap: map)
        store("pair-wrestle-mid-\(idx)", alignRegionBottom(locked, to: targetBottom, xMax: 165))
    }
}

// Pair 5. PAIR-HOP: Pre-align ground baseline and lock planted hind paws across all 8 pair-hop frames.
do {
    let baseNames = (0..<4).map { "pair-hop-\($0)" }
    let targetBottom = opaqueStats(rgba(frameMap["pair-hop-3"]!)).box.maxY
    let map: ([UInt8]) -> [Float] = { hindPawsAnchorMap($0, yMin: 375, leftMaxX: 185, rightMinX: 365) }
    let refImg = alignRegionBottom(frameMap["pair-hop-0"]!, to: targetBottom, targetCx: 256.0)
    store("pair-hop-0", refImg)
    let ref = map(rgba(refImg))
    for i in 1..<4 {
        let name = "pair-hop-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom, targetCx: 256.0)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 375, yEnd: 495, featureMap: map)
        store(name, alignRegionBottom(locked, to: targetBottom))
    }
    for (idx, img) in cutExtraPairCells("pair-hop-extra-sheet", matchBaseNames: baseNames).enumerated() {
        let pre = alignRegionBottom(img, to: targetBottom, targetCx: 256.0)
        let locked = lockAnchor(candidate: pre, to: ref, yStart: 375, yEnd: 495, featureMap: map)
        store("pair-hop-mid-\(idx)", alignRegionBottom(locked, to: targetBottom))
    }
}

// Pair 6. PAIR-DIG: Pre-align baseline and lock shared brown dirt mound across base + extra frames.
do {
    let baseNames = (0..<4).map { "pair-dig-\($0)" }
    let refImg = frameMap["pair-dig-0"]!
    let targetBottom = opaqueStats(rgba(refImg)).box.maxY
    let ref = pairDigAnchorMap(rgba(refImg))
    for i in 1..<4 {
        let name = "pair-dig-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom)
        store(name, lockAnchor(candidate: pre, to: ref, yStart: 335, yEnd: 495, featureMap: pairDigAnchorMap))
    }
    // Cells (1,0), (0,1), (1,1) provide 3 crisp distinct midpoints bridging the 4 base dig keyframes.
    let extraCells: [(String, (Int, Int))] = [
        ("pair-dig-mid-1", (1, 0)),
        ("pair-dig-mid-2", (0, 1)),
        ("pair-dig-mid-3", (1, 1)),
    ]
    let mids = cutExtraPairCells("pair-dig-extra-sheet", cells: extraCells.map(\.1), matchBaseNames: baseNames)
    for ((name, _), img) in zip(extraCells, mids) {
        let pre = alignRegionBottom(img, to: targetBottom)
        store(name, lockAnchor(candidate: pre, to: ref, yStart: 335, yEnd: 495, featureMap: pairDigAnchorMap))
    }
}

// Pair 7. PAIR-SPLASH: Pre-align baseline and lock blue kiddie pool across all 8 pair-splash frames.
do {
    let baseNames = (0..<4).map { "pair-splash-\($0)" }
    let refImg = frameMap["pair-splash-0"]!
    let targetBottom = opaqueStats(rgba(refImg)).box.maxY
    let ref = splashAnchorMap(rgba(refImg))
    for i in 1..<4 {
        let name = "pair-splash-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: targetBottom)
        store(name, lockAnchor(candidate: pre, to: ref, yStart: 265, yEnd: 495, featureMap: splashAnchorMap))
    }
    for (idx, img) in cutExtraPairCells("pair-splash-extra-sheet", matchBaseNames: baseNames).enumerated() {
        let pre = alignRegionBottom(img, to: targetBottom)
        store("pair-splash-mid-\(idx)", lockAnchor(candidate: pre, to: ref, yStart: 265, yEnd: 495, featureMap: splashAnchorMap))
    }
}

// Pair 8. PAIR-STEAL: Align all 8 bone-steal story frames on a coherent shared ground line.
do {
    let baseNames = (0..<4).map { "pair-steal-\($0)" }
    let targetBottom = opaqueStats(rgba(frameMap["pair-steal-0"]!)).box.maxY
    for name in baseNames {
        let st = opaqueStats(rgba(frameMap[name]!))
        store(name, transformClamped(frameMap[name]!, scale: 1.0,
                                     dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
    }
    for (idx, img) in cutExtraPairCells("pair-steal-extra-sheet", matchBaseNames: baseNames).enumerated() {
        let st = opaqueStats(rgba(img))
        store("pair-steal-mid-\(idx)", transformClamped(img, scale: 1.0,
                                                        dx: 256.0 - st.cx, dyTopDown: Double(targetBottom - st.box.maxY)))
    }
}

// Pair 9. PAIR-ENTER & PAIR-EXIT: Lock the stationary left cream dog (scale + paws) while the friend enters/exits.
do {
    let enterRefImg = frameMap["pair-enter-0"]!
    let enterLeftSt = opaqueStatsInRegion(rgba(enterRefImg), xMax: 280)
    let enterMap: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 340, xMax: 280) }
    let enterRef = enterMap(rgba(enterRefImg))
    for i in 1..<4 {
        let name = "pair-enter-\(i)"
        let pre = alignRegionBottom(frameMap[name]!, to: enterLeftSt.box.maxY, xMax: 280, targetCx: enterLeftSt.cx)
        store(name, lockAnchor(candidate: pre, to: enterRef, yStart: 340, yEnd: 495, featureMap: enterMap))
    }
    // Use all three crisp unclipped entering midpoints (TL arrival, TR mid-bound, BL deceleration) from pair-enter-extra-sheet.
    let enterExtraCells: [(String, (Int, Int))] = [
        ("pair-enter-mid-0", (0, 0)),
        ("pair-enter-mid-1", (1, 0)),
        ("pair-enter-mid-2", (0, 1)),
    ]
    let enterMids = cutExtraPairCells("pair-enter-extra-sheet", cells: enterExtraCells.map(\.1),
                                      scaleRegionRef: (enterRefImg, 280))
    for ((name, _), img) in zip(enterExtraCells, enterMids) {
        let pre = alignRegionBottom(img, to: enterLeftSt.box.maxY, xMax: 280, targetCx: enterLeftSt.cx)
        store(name, lockAnchor(candidate: pre, to: enterRef, yStart: 340, yEnd: 495, featureMap: enterMap))
    }

    let exitRefImg = frameMap["pair-exit-0"]!
    let exitFrontPaws = opaqueStatsInRegion(rgba(exitRefImg), xMin: 80, xMax: 240, yMin: 350)
    let exitMap: ([UInt8]) -> [Float] = { pawsAnchorMap($0, yMin: 350, xMax: 240) }
    let exitRef = exitMap(rgba(exitRefImg))
    for i in 1..<4 {
        let name = "pair-exit-\(i)"
        let raw = i == 3 ? clearLowerLeftBleed(frameMap[name]!, xCut: 52, yStart: 300) : frameMap[name]!
        let pre = alignRegionBottom(raw, to: exitFrontPaws.box.maxY, xMin: 80, xMax: 240, targetCx: exitFrontPaws.cx)
        let locked = lockAnchor(candidate: pre, to: exitRef, yStart: 350, yEnd: 495, featureMap: exitMap)
        store(name, i == 3 ? clearLowerLeftBleed(locked, xCut: 52, yStart: 300) : locked)
    }
    let exitMids = cutExtraPairCells("pair-exit-extra-sheet", xOffsets: [0, 0, 20, 0], scaleRegionRef: (exitRefImg, 250))
    for (idx, img) in exitMids.enumerated() {
        let raw = idx == 3 ? clearLowerLeftBleed(img, xCut: 52, yStart: 300) : img
        let pre = alignRegionBottom(raw, to: exitFrontPaws.box.maxY, xMin: 80, xMax: 240, targetCx: exitFrontPaws.cx)
        let locked = lockAnchor(candidate: pre, to: exitRef, yStart: 350, yEnd: 495, featureMap: exitMap)
        store("pair-exit-mid-\(idx)", idx == 3 ? clearLowerLeftBleed(locked, xCut: 52, yStart: 300) : locked)
    }
}

// Register the complete scenes on the stair edges, not the moving dog's bounding box.
let stairsLandmarks: [(sheet: String, prefix: String, cells: [(left: Double, right: Double, top: Double, base: Double)])] = [
    ("stairs-climb-sheet", "stairs-climb", [(40, 506, 233, 506), (36, 506, 233, 506), (37, 506, 201, 485), (36, 506, 201, 485)]),
    ("stairs-climb-extra-sheet", "stairs-climb-mid", [(81, 467, 250, 469), (82, 467, 250, 469), (72, 467, 232, 469), (72, 467, 232, 469)]),
    ("stairs-descend-sheet", "stairs-descend", [(48, 508, 249, 508), (48, 508, 249, 508), (36, 508, 232, 508), (36, 508, 232, 508)]),
    ("stairs-descend-extra-sheet", "stairs-descend-mid", [(82, 468, 250, 469), (82, 468, 250, 469), (72, 468, 236, 470), (72, 468, 236, 470)]),
]
for scene in stairsLandmarks {
    let pixels = rgba(load(scene.sheet))
    for (index, cellEdges) in scene.cells.enumerated() {
        let frame = key(pixels, sheetName: scene.sheet, column: index % 2, row: index / 2)
        let scaleX = 440 / (cellEdges.right - cellEdges.left)
        let scaleY = 259 / (cellEdges.base - cellEdges.top)
        let target = context(width: canvas, height: canvas)
        target.draw(image(frame.pixels, width: cell, height: cell), in: CGRect(
            x: 47 - cellEdges.left * scaleX,
            y: 28 - (Double(cell) - cellEdges.base) * scaleY,
            width: Double(cell) * scaleX, height: Double(cell) * scaleY))
        store("\(scene.prefix)-\(index)", target.makeImage()!)
    }
}

let frames: [(name: String, image: CGImage)] = frameOrder.map { ($0, frameMap[$0]!) }

// Verification: alpha present, transparent perimeter, no visible green left.
for (name, frame) in frames {
    let bytes = rgba(frame)
    var perimeter = 0, green = 0, opaque = 0
    for y in 0..<canvas {
        for x in 0..<canvas {
            let i = (y * canvas + x) * 4
            let r = Int(bytes[i]), g = Int(bytes[i + 1]), b = Int(bytes[i + 2]), a = Int(bytes[i + 3])
            if a > 0 && (x == 0 || y == 0 || x == canvas - 1 || y == canvas - 1) { perimeter += 1 }
            if a > 128 { opaque += 1; if g - max(r, b) > 24 { green += 1 } }
        }
    }
    let ok = frame.alphaInfo != .none && perimeter == 0 && green == 0 && opaque > 0
    if !checking || !ok {
        print("\(ok ? "ok  " : "FAIL") \(name).png \(canvas)×\(canvas) opaque=\(opaque) perimeter=\(perimeter) green=\(green)")
    }
    if !ok { exit(1) }
}

if !checking { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
for (name, frame) in frames {
    let url = output.appendingPathComponent(name + ".png")
    if checking {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let bundled = CGImageSourceCreateImageAtIndex(source, 0, nil),
              bundled.width == frame.width, bundled.height == frame.height,
              rgba(bundled) == rgba(frame) else { fail("missing or changed dog asset: \(url.lastPathComponent)") }
    } else {
        write(frame, to: url)
    }
}
if checking {
    print("\(frames.count) dog assets match.")
    exit(0)
}

// Review sheet: every frame as a 128×128 thumbnail on a dark and on a light background to expose fringes without excessive RAM.
let thumb = 128, columns = 8, rows = (frames.count + columns - 1) / columns
let sheet = context(width: thumb * columns, height: thumb * rows * 2)
for (band, gray) in [(0, 0.20), (1, 0.92)] {
    sheet.setFillColor(CGColor(srgbRed: gray, green: gray + 0.02, blue: gray + 0.06, alpha: 1))
    sheet.fill(CGRect(x: 0, y: thumb * rows * (1 - band), width: thumb * columns, height: thumb * rows))
    for (index, frame) in frames.enumerated() {
        let x = index % columns * thumb
        let y = thumb * rows * (2 - band) - (index / columns + 1) * thumb
        sheet.draw(frame.image, in: CGRect(x: x, y: y, width: thumb, height: thumb))
    }
}
try FileManager.default.createDirectory(at: URL(fileURLWithPath: ".build"), withIntermediateDirectories: true)
write(sheet.makeImage()!, to: URL(fileURLWithPath: ".build/dog-contact-sheet.png"))
print("scale \(String(format: "%.3f", scale)); \(frames.count) frames written; contact sheet .build/dog-contact-sheet.png")
