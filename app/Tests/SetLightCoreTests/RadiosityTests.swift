import Foundation
import Testing
import simd
@testable import SetLightCore

private typealias Patch = Radiosity.Patch

#if DEBUG
private let release = false
#else
private let release = true
#endif

/// A square cut into k×k patches. u×v need not equal the normal.
private func square(_ origin: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, normal: SIMD3<Float>, k: Int) -> [Patch] {
    let du = u / Float(k), dv = v / Float(k)
    return (0..<k * k).map {
        Patch(center: origin + du * (Float($0 % k) + 0.5) + dv * (Float($0 / k) + 0.5), normal: normal, du: du, dv: dv, rho: 0)
    }
}

/// Form factor from the first square (the first half of `p`) to the second.
private func squareFactor(_ p: [Patch], h: Float) -> Float {
    let F = Radiosity.formFactors(p, h: h, closed: false), n = p.count
    var flux: Float = 0
    for i in 0..<n / 2 { for j in n / 2..<n { flux += p[i].area * F[i * n + j] } }
    return flux   // both squares are 1 m²
}

private struct Solved {
    let patches: [Patch]
    let F: [Float]
    init(_ room: Room) {
        patches = Radiosity.patches(room: room)
        F = Radiosity.formFactors(patches, h: Radiosity.patchSize(room: room), closed: room.hasCeiling)
    }
    func solve(rho: Float, _ Ed: [Float]) -> Radiosity.Solution {
        Radiosity.solve(F: F, rho: [Float](repeating: rho, count: patches.count), Ed: Ed.map { SIMD3(repeating: $0) })
    }
    /// 1000 lx on the central 2×2 m of the floor, weighted by each patch's overlap.
    var floorSquare: [Float] {
        patches.map { p in
            guard p.normal.y > 0.5 else { return 0 }
            func overlap(_ c: Float, _ size: Float) -> Float { max(0, min(1, c + size / 2) - max(-1, c - size / 2)) }
            return 1000 * overlap(p.center.x, abs(p.du.x)) * overlap(p.center.z, abs(p.dv.z)) / p.area
        }
    }
    func indirectFlux(_ s: Radiosity.Solution) -> Float { zip(patches, s.Eind).reduce(0) { $0 + $1.0.area * $1.1.y } }
}

private let closed = Solved(Room(hasCeiling: true))

@Suite struct RadiosityTests {
    @Test func formFactorsMatchAnalytic() {
        for k in [3, 4] {   // cells of 0.33 and 0.25 m, around the real patch size
            let h = 1 / Float(k)
            let a = square([0, 0, 0], [1, 0, 0], [0, 0, 1], normal: [0, 1, 0], k: k)
            let parallel = squareFactor(a + square([0, 1, 0], [1, 0, 0], [0, 0, 1], normal: [0, -1, 0], k: k), h: h)
            let perpendicular = squareFactor(a + square([0, 0, 0], [0, 1, 0], [0, 0, 1], normal: [1, 0, 0], k: k), h: h)
            print("k \(k): parallel \(parallel), perpendicular \(perpendicular)")
            #expect(abs(parallel - 0.1998) <= 0.015 * 0.1998)
            #expect(abs(perpendicular - 0.2) <= 0.03 * 0.2)
        }
    }

    @Test func closedRoomRowsAndReciprocity() {
        let p = closed.patches, n = p.count
        let F = Radiosity.formFactors(p, h: Radiosity.patchSize(room: Room(hasCeiling: true)), closed: false)
        var lo: Float = 2, hi: Float = 0, worst: Float = 0
        for i in 0..<n {
            let sum = F[i * n..<(i + 1) * n].reduce(0, +)
            lo = min(lo, sum); hi = max(hi, sum)
            for j in 0..<n { worst = max(worst, abs(p[i].area * F[i * n + j] - p[j].area * F[j * n + i])) }
        }
        print("\(n) patches, row sums \(lo) ... \(hi), reciprocity error \(worst)")
        #expect(lo >= 0.98 && hi <= 1.02)
        #expect(worst <= 1e-6)
    }

    @Test func integratingSphere() {
        let Ed = [Float](repeating: 100, count: closed.patches.count)
        let half = closed.solve(rho: 0.5, Ed)
        #expect(half.M.allSatisfy { abs($0.y - 100) <= 1 })
        for n: SIMD3<Float> in [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]] {
            let e = Radiosity.gather(p: [0, 1.5, 0], n: n, patches: closed.patches, M: half.M).y
            print("centre \(n): \(e) lx")
            #expect(abs(e - 100) <= 2)
        }
        let bright = closed.solve(rho: 0.8, Ed)
        print("rho 0.8: M \(bright.M.map(\.y).min()!) ... \(bright.M.map(\.y).max()!) after \(bright.iterations)")
        #expect(bright.M.allSatisfy { abs($0.y - 400) <= 4 })
    }

    @Test func energyClosedAndOpen() {
        let Ed = closed.floorSquare
        let direct = zip(closed.patches, Ed).reduce(0) { $0 + $1.0.area * $1.1 }
        #expect(abs(direct - 4000) < 1)
        let flux = closed.indirectFlux(closed.solve(rho: 0.5, Ed))
        print("closed indirect flux \(flux) lm")
        #expect(abs(flux - 4000) <= 40)

        let open = Solved(Room(hasCeiling: false))
        let openFlux = open.indirectFlux(open.solve(rho: 0.5, open.floorSquare))
        print("open indirect flux \(openFlux) lm")
        #expect(openFlux > 0 && openFlux < 4000)
        #expect(open.solve(rho: 0, open.floorSquare).M.allSatisfy { $0 == .zero })
    }

    @Test func pointGather() {
        let M = closed.patches.map { SIMD3<Float>(repeating: $0.normal.y > 0.5 ? 100 : 0) }
        let e = Radiosity.gather(p: [0, 1, 0], n: [0, -1, 0], patches: closed.patches, M: M).y
        print("point gather \(e) lx")
        #expect(abs(e - 90) <= 0.9)
    }

    @Test func warmStart() {
        let Ed = closed.floorSquare
        let first = closed.solve(rho: 0.5, Ed)
        let next = Radiosity.solve(F: closed.F, rho: [Float](repeating: 0.5, count: Ed.count),
                                   Ed: Ed.map { SIMD3(repeating: $0 * 1.01) }, warm: first.M, maxIter: 8)
        print("warm start converged after \(next.iterations)")
        #expect(next.converged)
    }

    @Test(.enabled(if: release)) func speed() {
        let room = Room()
        let ceiling = Room(hasCeiling: true)   // the larger case
        for r in [room, ceiling] {
            let p = Radiosity.patches(room: r)
            var start = Date()
            let F = Radiosity.formFactors(p, h: Radiosity.patchSize(room: r), closed: r.hasCeiling)
            let build = Date().timeIntervalSince(start) * 1000
            let rho = [Float](repeating: 0.5, count: p.count), Ed = [SIMD3<Float>](repeating: .one, count: p.count)
            var M = Ed
            start = Date()
            for _ in 0..<20 { M = Radiosity.solve(F: F, rho: rho, Ed: Ed, warm: M.map { $0 * 0.5 }, maxIter: 1).M }
            let iteration = Date().timeIntervalSince(start) * 50
            print("\(p.count) patches: form factors \(build) ms, iteration \(iteration) ms")
            #expect(build < 200)
            #expect(iteration < 2)
        }
    }
}
