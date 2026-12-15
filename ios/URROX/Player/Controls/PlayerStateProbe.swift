import SwiftUI

#if DEBUG
/// Debug builds only: exposes the real playback state to UI tests (engine, playing, position, duration, failure),
/// so automated tests verify that video actually plays instead of just that the player opened.
struct PlayerStateProbe: View {
    @Environment(PlayerController.self) private var pc
    var body: some View {
        let v = "engine=\(pc.engine == .av ? "av" : "mpv");playing=\(pc.isPlaying);buffering=\(pc.buffering);pos=\(Int(pc.position));dur=\(Int(pc.duration));rate=\(pc.rate);fill=\(pc.fillsScreen);live=\(pc.isLive);failed=\(pc.failed ?? "")"
        Color.clear
            .frame(width: 2, height: 2)
            .accessibilityElement()
            .accessibilityIdentifier("player.state")
            .accessibilityLabel(Text(verbatim: "player state"))
            .accessibilityValue(Text(verbatim: v))
            .allowsHitTesting(false)
    }
}
#endif
