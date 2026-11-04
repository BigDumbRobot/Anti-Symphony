import SwiftUI

// SwiftUI's classic @State property wrapper under a name of our own.
// In the macOS 27 SDK, `@State` resolves to a compiler macro whose plugin ships only with
// full Xcode, so a Command Line Tools build fails. This alias keeps the property wrapper,
// which every SDK still has.
typealias ViewState<Value> = SwiftUI.State<Value>
