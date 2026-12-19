// nbime-azookey: azooKey (+ Zenzai) conversion server for NBInputMethod.
// Protocol: see ../../../PROTOCOL.md
//
// usage: nbime-azookey [--zenz MODEL.gguf [--zenzai-off]] [--limit N] [--socket PATH]
import Foundation
#if canImport(Glibc)
import Glibc
#endif
import KanaKanjiConverterModuleWithDefaultDictionary

let maxCandidates = 9

// MARK: arguments

var zenzPath: String? = nil
/// Zenzai in use: the model stays loaded either way, so ZENZAI switches at once.
var zenzaiOn = true
var inferenceLimit = 1
var socketPath = "/tmp/nbime-\(getuid())/azookey.sock"
do {
    var args = CommandLine.arguments.dropFirst().makeIterator()
    while let a = args.next() {
        switch a {
        case "--zenz": zenzPath = args.next()
        case "--zenzai-off": zenzaiOn = false
        case "--limit": inferenceLimit = Int(args.next() ?? "") ?? 1
        case "--socket": socketPath = args.next() ?? socketPath
        default:
            FileHandle.standardError.write("usage: nbime-azookey [--zenz MODEL [--zenzai-off]] [--limit N] [--socket PATH]\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

// MARK: engine

func toHiragana(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map {
        (0x30A1...0x30F6).contains($0.value) ? Unicode.Scalar($0.value - 0x60)! : $0
    }))
}

/// Hiragana, the long-vowel mark and the iteration marks.
func isHiraganaOrMark(_ u: Unicode.Scalar) -> Bool {
    (0x3041...0x309F).contains(u.value) || u.value == 0x30FC
}

func isPunctuation(_ s: String) -> Bool {
    s.unicodeScalars.allSatisfy { (0x3000...0x303F).contains($0.value) || (0xFF01...0xFF0F).contains($0.value) || CharacterSet.punctuationCharacters.contains($0) }
}

func toKatakana(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map {
        (0x3041...0x3096).contains($0.value) ? Unicode.Scalar($0.value + 0x60)! : $0
    }))
}

final class Engine {
    private let converter = KanaKanjiConverter.withDefaultDictionary()
    private let lock = NSLock()
    /// The user dictionary's (reading, word) pairs.
    private var userWords: [(String, String)] = []

    /// The best conversion of `kana`. Zenzai doesn't know the user's own
    /// words and talks the lattice out of them: when one's reading is in
    /// `kana` but Zenzai's best lacks the word, the dictionary's best
    /// that has it wins.
    private func best(kana: String, leftContext: String) -> (text: String, words: [(String, String)])? {
        let first = wholeCandidates(kana: kana, leftContext: leftContext).first
        guard zenzPath != nil, zenzaiOn else { return first }
        let wanted = userWords.filter { kana.contains($0.0) && !(first?.text.contains($0.1) ?? false) }
        if wanted.isEmpty { return first }
        if let plain = wholeCandidates(kana: kana, leftContext: leftContext, useZenzai: false).first,
           wanted.contains(where: { plain.text.contains($0.1) }) {
            return plain
        }
        return first
    }

    private func options(leftContext: String, useZenzai: Bool = true, nBest: Int = 10) -> ConvertRequestOptions {
        let zenzai: ConvertRequestOptions.ZenzaiMode
        if let zenzPath, useZenzai, zenzaiOn {
            zenzai = .on(
                weight: URL(fileURLWithPath: zenzPath),
                inferenceLimit: inferenceLimit,
                personalizationMode: nil,
                versionDependentMode: .v3(.init(leftSideContext: leftContext.isEmpty ? nil : leftContext))
            )
        } else {
            zenzai = .off
        }
        return ConvertRequestOptions(
            N_best: nBest,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            keyboardLanguage: .ja_JP,
            englishCandidateInRoman2KanaInput: false,
            fullWidthRomanCandidate: false,
            halfWidthKanaCandidate: false,
            learningType: .nothing,
            maxMemoryCount: 0,
            shouldResetMemory: false,
            memoryDirectoryURL: URL(fileURLWithPath: ""),
            sharedContainerURL: URL(fileURLWithPath: ""),
            textReplacer: .withDefaultEmojiDictionary(),
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            zenzaiMode: zenzai,
            metadata: .init(versionString: "nbime-azookey 0.1")
        )
    }

    /// USERDICT: ~/Library/NBIME/userdict.tsv (reading TAB word TAB kind)
    /// as azooKey's dynamic user dictionary, which the lattice uses like
    /// its own words, so a registered word is found inside a sentence.
    func loadUserDictionary() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let path = NSHomeDirectory() + "/Library/NBIME/userdict.tsv"
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        var words: [DicdataElement] = []
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 2, !f[0].isEmpty, !f[1].isEmpty else { continue }
            let cid: Int
            switch f.count > 2 ? f[2] : "" {
            case "人名": cid = CIDData.人名一般.cid
            case "地名": cid = CIDData.地名一般.cid
            default: cid = CIDData.固有名詞.cid
            }
            words.append(DicdataElement(word: f[1], ruby: toKatakana(f[0]), cid: cid,
                                        mid: MIDData.一般.mid, value: -10))
        }
        converter.importDynamicUserDictionary(words)
        userWords = words.map { (toHiragana($0.ruby), $0.word) }
        return words.count
    }

    /// "on", "off", or "none" (no model loaded).
    var zenzaiState: String {
        lock.lock()
        defer { lock.unlock() }
        return zenzPath == nil ? "none" : zenzaiOn ? "on" : "off"
    }

    func setZenzai(_ on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        zenzaiOn = on
    }

    func convert(kana: String, leftContext: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(wholeCandidates(kana: kana, leftContext: leftContext).map(\.text).prefix(maxCandidates))
    }

    /// Candidates whose reading is all of `kana`, best first, with the
    /// words they are made of (text, reading in hiragana).
    private func wholeCandidates(kana: String, leftContext: String, useZenzai: Bool = true, nBest: Int = 10) -> [(text: String, words: [(String, String)])] {
        var text = ComposingText()
        text.insertAtCursorPosition(kana, inputStyle: .direct)
        let result = converter.requestCandidates(text, options: options(leftContext: leftContext, useZenzai: useZenzai, nBest: nBest))
        converter.stopComposition()
        let reading = toKatakana(kana)
        var seen = Set<String>()
        var out: [(String, [(String, String)])] = []
        for c in result.mainResults
        where c.data.reduce(into: "", { $0.append(contentsOf: $1.ruby) }) == reading {
            if seen.insert(c.text).inserted {
                out.append((c.text, c.data.map { ($0.word, toHiragana($0.ruby)) }))
            }
        }
        return out
    }

    /// Bunsetsu from the words of a conversion: a word with kanji or
    /// katakana starts a segment, kana-only words (particles, endings)
    /// join the one before.
    private func group(_ words: [(String, String)]) -> [(text: String, reading: String)] {
        var segs: [(text: String, reading: String)] = []
        for (word, reading) in words {
            let content = word.unicodeScalars.contains { !isHiraganaOrMark($0) }
            if segs.isEmpty || (content && !isPunctuation(word)) {
                segs.append((word, reading))
            } else {
                segs[segs.count - 1].text += word
                segs[segs.count - 1].reading += reading
            }
        }
        return segs
    }

    /// SEGMENT: segments of `kana`; the first ones have the lengths in
    /// `fixed`. Each comes with its best candidate only: CANDIDATES gives
    /// the rest when the user asks.
    func segment(kana: String, leftContext: String, fixed: [Int]) -> [(reading: String, candidates: [String])] {
        lock.lock()
        defer { lock.unlock() }
        var out: [(String, [String])] = []
        var rest = Substring(kana)
        var context = leftContext
        for len in fixed where len > 0 && len <= rest.count {
            let reading = String(rest.prefix(len))
            let best = best(kana: reading, leftContext: context)?.text ?? reading
            out.append((reading, [best]))
            context += best
            rest = rest.dropFirst(len)
        }
        if !rest.isEmpty {
            let remainder = String(rest)
            if let best = best(kana: remainder, leftContext: context) {
                for g in group(best.words) {
                    out.append((g.reading, [g.text]))
                }
            } else {
                out.append((remainder, [remainder]))
            }
        }
        return out
    }

    /// CANDIDATES: every whole candidate for one segment's reading.
    func candidates(reading: String, leftContext: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        // Zenzai's choice first, then the dictionary's wider list (Zenzai
        // keeps only a few whole candidates).
        var out = wholeCandidates(kana: reading, leftContext: leftContext).map(\.text)
        if zenzPath != nil && zenzaiOn {
            for c in wholeCandidates(kana: reading, leftContext: leftContext, useZenzai: false, nBest: 30)
            where !out.contains(c.text) {
                out.append(c.text)
            }
        }
        // The reading as is (hiragana, katakana) goes last, unless it is
        // the best.
        let plain = Set([reading, toKatakana(reading)])
        let head = out.prefix(1)
        let tail = out.dropFirst()
        return Array(head) + tail.filter { !plain.contains($0) } + tail.filter { plain.contains($0) }
    }
}

let engine = Engine()
_ = engine.loadUserDictionary()
// Load the dictionary (and the model) now, not on the first keystroke.
_ = engine.convert(kana: "にほんご", leftContext: "")

// MARK: socket server

func readLine(_ fd: Int32) -> String? {
    var bytes: [UInt8] = []
    var c: UInt8 = 0
    while true {
        let r = read(fd, &c, 1)
        if r <= 0 { return nil }
        if c == 0x0A { break }
        bytes.append(c)
    }
    return String(decoding: bytes, as: UTF8.self)
}

func writeAll(_ fd: Int32, _ s: String) {
    let data = Array(s.utf8)
    let count = data.count
    var off = 0
    while off < count {
        let w = data.withUnsafeBytes { write(fd, $0.baseAddress! + off, count - off) }
        if w <= 0 { return }
        off += w
    }
}

func serve(_ fd: Int32) {
    defer { close(fd) }
    while let line = readLine(fd) {
        if line == "PING" {
            writeAll(fd, "OK\tazookey\(engine.zenzaiState == "on" ? "+zenzai" : "")\n")
        } else if line == "USERDICT" {
            writeAll(fd, "OK\t\(engine.loadUserDictionary())\n")
        } else if line == "STATUS" {
            writeAll(fd, "OK\tzenzai=\(engine.zenzaiState)\n")
        } else if line.hasPrefix("ZENZAI\t") {
            let v = line.dropFirst(7)
            guard zenzPath != nil else { writeAll(fd, "ERR\tno zenzai model loaded\n"); continue }
            guard v == "on" || v == "off" else { writeAll(fd, "ERR\tbad request\n"); continue }
            engine.setZenzai(v == "on")
            writeAll(fd, "OK\tzenzai=\(engine.zenzaiState)\n")
        } else if line.hasPrefix("CONVERT\t") {
            let f = line.dropFirst(8).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard f.count == 2 else { writeAll(fd, "ERR\tbad request\n"); continue }
            let cands = engine.convert(kana: String(f[1]), leftContext: String(f[0]))
            writeAll(fd, "OK\t\(cands.count)\n" + cands.map { $0 + "\n" }.joined())
        } else if line.hasPrefix("SEGMENT\t") {
            let f = line.dropFirst(8).split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count >= 2 else { writeAll(fd, "ERR\tbad request\n"); continue }
            let fixed = f.count > 2 ? f[2].split(separator: ",").compactMap { Int($0) } : []
            let segs = engine.segment(kana: String(f[1]), leftContext: String(f[0]), fixed: fixed)
            writeAll(fd, "OK\t\(segs.count)\n" + segs.map { ([$0.reading] + $0.candidates).joined(separator: "\t") + "\n" }.joined())
        } else if line.hasPrefix("CANDIDATES\t") {
            let f = line.dropFirst(11).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard f.count == 2 else { writeAll(fd, "ERR\tbad request\n"); continue }
            let cands = Array(engine.candidates(reading: String(f[1]), leftContext: String(f[0])).prefix(30))
            writeAll(fd, "OK\t\(cands.count)\n" + cands.map { $0 + "\n" }.joined())
        } else {
            writeAll(fd, "ERR\tunknown command\n")
        }
    }
}

signal(SIGPIPE, SIG_IGN)
let dir = (socketPath as NSString).deletingLastPathComponent
mkdir(dir, 0o700)
unlink(socketPath)
let ls = socket(AF_UNIX, Int32(SOCK_STREAM), 0)
var sa = sockaddr_un()
sa.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &sa.sun_path) { buf in
    let p = Array(socketPath.utf8.prefix(buf.count - 1)) + [0]
    buf.copyBytes(from: p)
}
let bound = withUnsafePointer(to: &sa) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(ls, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard bound == 0, listen(ls, 16) == 0 else {
    FileHandle.standardError.write("nbime-azookey: \(socketPath): \(String(cString: strerror(errno)))\n".data(using: .utf8)!)
    exit(1)
}
chmod(socketPath, 0o600)
FileHandle.standardError.write("nbime-azookey: listening on \(socketPath) (zenzai: \(zenzPath ?? "none")\(zenzaiOn ? "" : ", off"))\n".data(using: .utf8)!)

while true {
    let fd = accept(ls, nil, nil)
    if fd < 0 {
        if errno == EINTR { continue }
        break
    }
    Thread.detachNewThread { serve(fd) }
}
