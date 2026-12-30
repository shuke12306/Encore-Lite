// Key paths and types with Objective-C protocols, which Swift 6 writes in a way that iOS 15 to 17.3 cannot read. Duolingo ended here on iOS 17.1
// without tweak injection. Each value lies between two others: a protocol taken for one of Swift's own would have one word too many.
import Foundation

@objc protocol Named { var name: String { get } }
final class Item: NSObject, Named, NSCopying {
    let name: String
    init(_ name: String) { self.name = name }
    func copy(with zone: NSZone? = nil) -> Any { self }
}
struct Box<Value> { var before = 11; var value: Value; var after = 22 }
struct Holder {
    var before = 1
    var named: any Named
    var copied: any NSCopying
    var maybe: (any Named)?
    var both: any Named & NSCopying
    var list: [any Named]
    var box: Box<any Named>
    var after = 2
}

// As the runtime has it: the compiler knows the size of what it sees.
@inline(never) func size(_ type: Any.Type) -> Int {
    func measure<T>(_ type: T.Type) -> Int { MemoryLayout<T>.size }
    return _openExistential(type, do: measure)
}
@inline(never) func check(_ good: Bool, _ what: String) { print(good ? "ok  " : "FAIL", what); if !good { failures += 1 } }
nonisolated(unsafe) var failures = 0

@main struct Client {
    static func main() {
        let item = Item("one")
        let holder = Holder(named: item, copied: item, maybe: item, both: item, list: [item], box: Box(value: item))
        let paths: [PartialKeyPath<Holder>] = [\.named, \.copied, \.maybe, \.both, \.list, \.box, \.box.value, \.after]
        check(paths.count == 8, "key paths are made")
        check(holder[keyPath: \Holder.named].name == "one", "a protocol of the app")
        check((holder[keyPath: \Holder.copied] as? Item) === item, "a protocol of Foundation")
        check(holder[keyPath: \Holder.maybe]?.name == "one", "an optional one")
        check(holder[keyPath: \Holder.both].name == "one", "two together")
        check(holder[keyPath: \Holder.list].first?.name == "one", "in an array")
        check(holder[keyPath: \Holder.box.value].name == "one", "in a generic type")
        check(holder[keyPath: \Holder.box.after] == 22 && holder[keyPath: \Holder.after] == 2, "what lies behind it")
        let sizes = paths.map { size(type(of: $0).valueType) }
        check(sizes == [8, 8, 8, 8, 8, 24, 8, 8], "one word each \(sizes)")
        check(type(of: \Holder.named as AnyKeyPath).valueType == (any Named).self, "the same type as everywhere else")
        var seen: [String] = []
        for child in Mirror(reflecting: holder).children { seen.append(child.label ?? "") }
        check(seen == ["before", "named", "copied", "maybe", "both", "list", "box", "after"], "reflection reads the fields")
        print(failures == 0 ? "PASS" : "FAILED \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
}
