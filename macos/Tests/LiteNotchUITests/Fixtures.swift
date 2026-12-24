import Foundation

@testable import LiteNotchUI

/// A view model from `macos/Fixtures`.
func fixture(_ name: String) throws -> ViewModel {
    try ViewModel.decode(Data(contentsOf: fixtureDir.appendingPathComponent("\(name).json")))
}

/// `macos/Fixtures`.
let fixtureDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures")
