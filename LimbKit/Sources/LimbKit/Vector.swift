public typealias Vec3 = SIMD3<Float>

extension SIMD3 where Scalar == Float {
    func dot(_ o: Self) -> Float { (self * o).sum() }
    func cross(_ o: Self) -> Self {
        Self(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }
    var norm: Float { dot(self).squareRoot() }
    var unit: Self {
        let n = norm
        return n > 0 ? self / n : self
    }
}
