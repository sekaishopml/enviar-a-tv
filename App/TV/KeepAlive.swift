import AVFoundation

/// iOS duerme las apps que quedan en segundo plano. Un audio en silencio mantiene viva
/// la retransmisión al cambiar de app, igual que hacen otras apps de este tipo.
@MainActor
final class KeepAlive {
    private var player: AVAudioPlayer?

    func start() {
        guard player == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: Silence.wav())
        player?.numberOfLoops = -1
        player?.play()
    }

    func stop() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
