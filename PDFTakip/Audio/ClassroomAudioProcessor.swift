import Foundation
import AVFAudio
import Accelerate

/// Geniş sınıf ve uzak konuşmacı ortamları için gerçek zamanlı DSP ses işleyici:
/// 1) 100 Hz yüksek geçiren filtre (sıra/ayak/klima uğultusunu keser)
/// 2) Adaptif AGC (6-10 m uzaktaki kısık sesi 5.5x'e kadar yükseltir, sessizliği şişirmez)
/// 3) tanh yumuşak sınırlayıcı (yakındaki yüksek sesin patlamasını önler)
final class ClassroomAudioProcessor {
    private var currentGain: Float = 1.0
    private var prevInput: Float = 0.0
    private var prevOutput: Float = 0.0

    private let targetRMS: Float = 0.14
    private let noiseFloorRMS: Float = 0.0045
    private let maxGain: Float = 5.5
    private let minGain: Float = 0.85

    func reset() {
        currentGain = 1.0
        prevInput = 0.0
        prevOutput = 0.0
    }

    /// Tamponu yerinde (in-place) işler ve UI göstergesi için normalize [0.0, 1.0] ses seviyesi döner.
    func processInPlace(_ buffer: AVAudioPCMBuffer, sampleRate: Double, classroomMode: Bool) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0.0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0.0 }

        let samples = channelData[0]

        // Ham RMS hesapla
        var rms: Float = 0.0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(frameCount))

        guard classroomMode else {
            return min(1.0, rms * 8.0)
        }

        // 1. 100 Hz tek kutuplu yüksek geçiren filtre (uğultu/gürültü kesici)
        let dt = Float(1.0 / max(8000.0, sampleRate))
        let rc = Float(1.0 / (2.0 * Double.pi * 100.0))
        let alpha = rc / (rc + dt)

        var xPrev = prevInput
        var yPrev = prevOutput
        for i in 0..<frameCount {
            let x = samples[i]
            let y = alpha * (yPrev + x - xPrev)
            samples[i] = y
            xPrev = x
            yPrev = y
        }
        prevInput = xPrev
        prevOutput = yPrev

        // Filtre sonrası RMS
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(frameCount))

        // 2. Adaptif AGC: Gürültü eşiğinin üstündeki uzak sesleri yumuşakça yükselt
        if rms > noiseFloorRMS {
            let desiredGain = min(maxGain, max(minGain, targetRMS / max(rms, 0.0001)))
            let smoothing: Float = desiredGain < currentGain ? 0.35 : 0.14
            currentGain += (desiredGain - currentGain) * smoothing
        } else {
            // Sessizlikte kazancı yavaşça 1.2'ye çek ki sınıf arka plan hışırtısı büyümesin
            currentGain += (1.2 - currentGain) * 0.05
        }

        // 3. Kazancı uygula + tanh yumuşak sınırlayıcı (clipping koruması)
        var postRMSAcc: Float = 0.0
        let gain = currentGain
        for i in 0..<frameCount {
            let boosted = samples[i] * gain
            let limited = tanhf(boosted)
            samples[i] = limited
            postRMSAcc += limited * limited
        }

        let postRMS = sqrtf(postRMSAcc / Float(frameCount))
        return min(1.0, postRMS * 5.0)
    }
}
