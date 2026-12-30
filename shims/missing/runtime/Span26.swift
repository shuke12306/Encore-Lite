// Span of iOS 26 and its family: apps bring the code with them, but not the types. Module Swift (module-abi-name). The App Store sends iOS 26
// and later no libswiftCompatibilitySpan, which has them for older systems (tweak/patcher/rewrite.cpp).
@frozen public struct Span<Element: ~Copyable>: ~Escapable, Copyable, BitwiseCopyable {
  @usableFromInline internal let _pointer: UnsafeRawPointer?
  @usableFromInline internal let _count: Int
  @lifetime(immortal) public init() { _pointer = nil; _count = 0 }
}

// The place an app fills when it makes an array of a known size. Its functions come with the app, but not the type either.
@frozen public struct OutputSpan<Element: ~Copyable>: ~Copyable, ~Escapable {
  @usableFromInline internal let _pointer: UnsafeMutableRawPointer?
  public let capacity: Int
  @usableFromInline internal var _count: Int
  @lifetime(immortal) public init() { _pointer = nil; capacity = 0; _count = 0 }
  deinit {
    if _count > 0, let _pointer { _pointer.assumingMemoryBound(to: Element.self).deinitialize(count: _count) }
  }
}

@frozen public struct RawSpan: ~Escapable, Copyable, BitwiseCopyable {
  @usableFromInline internal let _pointer: UnsafeRawPointer?
  @usableFromInline internal let _count: Int
  @lifetime(immortal) public init() { _pointer = nil; _count = 0 }
}

@frozen public struct MutableSpan<Element: ~Copyable>: ~Copyable, ~Escapable {
  @usableFromInline internal let _pointer: UnsafeMutableRawPointer?
  @usableFromInline internal let _count: Int
  @lifetime(immortal) public init() { _pointer = nil; _count = 0 }
}

@frozen public struct MutableRawSpan: ~Copyable, ~Escapable {
  @usableFromInline internal let _pointer: UnsafeMutableRawPointer?
  @usableFromInline internal let _count: Int
  @lifetime(immortal) public init() { _pointer = nil; _count = 0 }
}

@frozen public struct OutputRawSpan: ~Copyable, ~Escapable {
  @usableFromInline internal let _pointer: UnsafeMutableRawPointer?
  public let capacity: Int
  @usableFromInline internal var _count: Int
  @lifetime(immortal) public init() { _pointer = nil; capacity = 0; _count = 0 }
}
