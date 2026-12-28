import Foundation

@testable import LiteNotchUI

/// What the old big card showed, now that it is a stack (`HomeTile.cardStack`):
/// the rule tests of the card run through the stack's own pick.
enum OldCard: Equatable { case day, body, media }

func bigCard(_ vm: ViewModel, nowMs: Int, held: TileKind? = nil) -> OldCard {
    let t = HomeTile.cardStack(vm.settings.day.homeCard)
    switch StackPick.pick(StackPick.pages(t, shown: { $0.shows(vm) }), auto: t.auto, vm, nowMs: nowMs, held: held) {
    case .day: return .day
    case .body: return .body
    default: return .media
    }
}
