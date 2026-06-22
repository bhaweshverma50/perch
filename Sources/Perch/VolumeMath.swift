enum VolumeMath {
    enum Direction { case up, down }
    static let step: Float = 1.0 / 16.0
    static func stepped(_ current: Float, _ dir: Direction) -> Float {
        let delta = dir == .up ? step : -step
        return min(1, max(0, (current + delta)))
    }
}
