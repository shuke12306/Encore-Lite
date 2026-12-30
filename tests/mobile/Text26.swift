// Fonts and text of iOS 26 (tweak/ios17/compat/Text26.swift, LineHeight26.swift), called as an app built with the SDK does: scripts/test_text26.sh.
import CoreText
import Foundation
import SwiftUI
import UIKit

func check(_ ok: Bool, _ what: String) { print(ok ? "ok" : "FAILED", what); if !ok { failures += 1 } }
nonisolated(unsafe) var failures = 0

struct Bold: AttributedStringKey { typealias Value = Int; static let name = "encore.test" }

@main struct Main {
    @MainActor static func height(_ view: some View) -> CGFloat {
        UIHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).height
    }
    @MainActor static func main() {
        let context = EnvironmentValues().fontResolutionContext
        let plain = Font.system(size: 20), twice = plain.scaled(by: 2)
        check(plain.resolve(in: context).pointSize == 20, "resolve gives the size")
        check(CTFontGetSize(plain.resolve(in: context).ctFont) == 20, "resolve gives the font")
        check(twice.resolve(in: context).pointSize == 40, "scaled by 2")
        check(plain.scaled(by: 1) == plain && twice != plain, "scaled fonts compare")       // where Hermes Agent ended
        check(twice.leading(.tight).resolve(in: context).pointSize == 40, "a modifier on a scaled font")
        check(plain.bold().resolve(in: context).isBold && !plain.resolve(in: context).isBold, "bold")
        check(plain.resolve(in: context) == plain.resolve(in: context), "resolved fonts compare")
        let one = height(Text("a").font(plain)), lines = Text("a\nb\nc").font(plain)
        let loose = height(lines.lineHeight(.exact(points: 60))), usual = height(lines), none = height(lines.lineHeight(nil))
        check(none == usual, "no height changes nothing")
        let own = CTFontGetAscent(plain.resolve(in: context).ctFont) + CTFontGetDescent(plain.resolve(in: context).ctFont) + CTFontGetLeading(plain.resolve(in: context).ctFont)
        check(abs(loose - usual - 2 * (60 - own)) < 3, "lines of 60 points: \(loose), usually \(usual), one \(one), of the font \(own)")
        check(height(lines.lineHeight(.exact(points: 15))) < usual, "closer lines")
        check(height(Group { Text("a\nb\nc") }.font(plain).padding(0).lineHeight(.exact(points: 60))) == loose, "the font of a view around it")
        check(height(Text("a\nb\nc").lineHeight(.exact(points: 60)).font(plain)) == loose, "the font given afterwards")

        var text = AttributedString("Hello "); var number = AttributedString("world"); number[Bold.self] = 7; text += number
        let box = Box(text), binding = Binding(get: { box.text }, set: { box.text = $0 })
        _ = TextEditor(text: binding, selection: .constant(AttributedTextSelection()))
        _ = TextField(LocalizedStringResource("Name"), text: .constant(""))
        for (new, marked) in [("Hello worlds", "worlds"), ("Hello, worlds", "worlds"), ("Hello, wds", "wds"), ("Hello, 👩‍👩‍👧wds", "wds"), ("", ""), ("aa", ""), ("aaa", "")] {
            box.text = encoreTypedForTest(new, box.text)
            let has = box.text.runs.filter { $0[Bold.self] == 7 }.map { String(box.text[$0.range].characters) }.joined()
            check(String(box.text.characters) == new && has == marked, "typed \"\(new)\", marked \"\(has)\"")
        }
        print(failures == 0 ? "PASS" : "FAIL"); exit(failures == 0 ? 0 : 1)
    }
}
final class Box { var text: AttributedString; init(_ text: AttributedString) { self.text = text } }
@_silgen_name("$s7SwiftUI11encoreTyped_4into10Foundation16AttributedStringVSS_AFtF")
func encoreTypedForTest(_ new: String, _ old: AttributedString) -> AttributedString
