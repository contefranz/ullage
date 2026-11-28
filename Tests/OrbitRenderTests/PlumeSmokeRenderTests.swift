import Foundation
import Metal
import XCTest
import OrbitCore
import OrbitScene
@testable import OrbitRender

/// The plumes' smoke on LR5's scattering function (`SmokeScattering`,
/// PlumeShaders' march): the columns a member adds at a point for its light
/// are a uniform column's chords through the point, at the member's own
/// extinction there. Towards the Sun, P2's self-shadow to the edge and the
/// whole line; along the ambient's axis, the same chords scaled by the
/// column's aspect as `GaussianMedium.ambientColumn` scales a Gaussian's,
/// which leaves the chord across the column in the axis' plane.
@MainActor
final class PlumeSmokeRenderTests: XCTestCase {
    static let probe = """
        kernel void plume_columns_probe(const device PlumeMember *members [[buffer(0)]],
                                        constant PlumeFrame &pf [[buffer(1)]],
                                        const device float4 *cases [[buffer(2)]],
                                        device float4 *out [[buffer(3)]],
                                        texture3d<float> noise [[texture(0)]], sampler ns [[sampler(0)]],
                                        uint id [[thread_position_in_grid]]) {
            // Each case: the point, then one direction for both the Sun and
            // the ambient's axis; the mean field's columns (a mixing jet's,
            // MODE 2, with no shutter depth: no fluctuation) and extinction.
            float4 c = cases[2 * id], d = cases[2 * id + 1];
            PlumeSample s = {0.0, 0.0, float3(0.0), 0.0, float3(0.0)};
            PlumeNoiseAt na = {members, 0, 1, 0.0, true, float2(0.0)};
            float4 columns = float4(0.0);
            plume_member_t<2>(s, members[0], 0, c.xyz, pf, na, noise, ns, columns, d.xyz, d.xyz);
            out[2 * id] = columns;
            out[2 * id + 1] = float4(s.absorption + s.scattering, 0.0, 0.0, 0.0);
        }

        kernel void plume_smoke_light_probe(const device float4 *cases [[buffer(0)]], device float4 *out [[buffer(1)]],
                                            texture3d<float> table [[texture(0)]], sampler linear [[sampler(0)]],
                                            uint id [[thread_position_in_grid]]) {
            // Each case: the Sun's lux and cosSun; the ambient's in-scatter and
            // cosAxis; E/π up and the albedo; E/π down and the phase; the columns.
            const device float4 *c = cases + 5 * id;
            out[id] = float4(plume_smokeLight(c[0].rgb, c[1].rgb, c[2].rgb, c[3].rgb, c[0].w, c[1].w, c[3].w, c[4],
                                              c[2].w, table, linear), 0.0);
        }
        """

    /// The probe's columns and extinction at each (point, direction).
    func gpuColumns(_ m: PlumeMember, _ cases: [(Vec3, Vec3)]) throws -> [(columns: SIMD4<Float>, extinction: Double)] {
        let device = try XCTUnwrap(RenderDevice.shared)
        let lib = try ShaderLibrary(device: device).library(ShaderModule(name: "ColumnsProbe", headers: ShaderModule.plume.headers,
                                                                         source: plumeShaderSource + Self.probe))
        let pipeline = try device.makeComputePipelineState(function: try XCTUnwrap(lib.makeFunction(name: "plume_columns_probe")))
        let noise = try VolumeNoise(device: device, library: try ShaderLibrary(device: device).library(.particle))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        var member = [Plumes.gpu(m, seed: 7)]
        var pf = JetFluctuationsRenderTests.frameUniforms()
        let c4 = cases.flatMap { p, d in
            [SIMD4(Float(p.x), Float(p.y), Float(p.z), 0), SIMD4(Float(d.x), Float(d.y), Float(d.z), 0)]
        }
        let caseBuffer = try XCTUnwrap(device.makeBuffer(bytes: c4, length: 16 * c4.count))
        let out = try XCTUnwrap(device.makeBuffer(length: 16 * c4.count, options: .storageModeShared))
        let cb = try XCTUnwrap(queue.makeCommandBuffer()), enc = try XCTUnwrap(cb.makeComputeCommandEncoder())
        noise.encodeIfNeeded(enc)
        enc.setComputePipelineState(pipeline)
        enc.setBytes(&member, length: MemoryLayout<PlumeMemberGPU>.stride, index: 0)
        enc.setBytes(&pf, length: MemoryLayout<PlumeFrameGPU>.stride, index: 1)
        enc.setBuffer(caseBuffer, offset: 0, index: 2)
        enc.setBuffer(out, offset: 0, index: 3)
        enc.setTexture(noise.texture, index: 0)
        enc.setSamplerState(noise.sampler, index: 0)
        enc.dispatchThreads(MTLSize(width: cases.count, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let p = out.contents().bindMemory(to: SIMD4<Float>.self, capacity: c4.count)
        return (0..<cases.count).map { (p[2 * $0], Double(p[2 * $0 + 1].x)) }
    }

    /// The march's smoke light (`plume_smokeLight`, the table on the GPU:
    /// half floats, filtered) against LR5's own source
    /// (`SmokeScattering.source`) and the table's on the CPU
    /// (`SmokeStreamsTable.source`), over lights and columns at random and
    /// the kerosene smoke's albedos: within 2 % of LR5's, 0.5 % of the
    /// CPU table's (or of a tenth of the brightest light where darker).
    func testSmokeLightIsSmokeScatterings() throws {
        let device = try XCTUnwrap(RenderDevice.shared)
        let lib = try ShaderLibrary(device: device).library(ShaderModule(name: "SmokeLightProbe", headers: ShaderModule.plume.headers,
                                                                         source: plumeShaderSource + Self.probe))
        let pipeline = try device.makeComputePipelineState(function: try XCTUnwrap(lib.makeFunction(name: "plume_smoke_light_probe")))
        let texture = try XCTUnwrap(Plumes.smokeTableTexture(device: device))
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sd.rAddressMode = .clampToEdge
        let sampler = try XCTUnwrap(device.makeSamplerState(descriptor: sd))
        let g = Plumes.smokeTableAsymmetry, table = SmokeStreamsTable(asymmetry: g)
        var state: UInt32 = 17
        func r() -> Double { ParticleRandom.uniform(&state) }
        var lights: [(SmokeScattering.Light, Double)] = []
        var data: [SIMD4<Float>] = []
        func f4(_ s: Spectrum3, _ w: Double) -> SIMD4<Float> { SIMD4(Float(s.r), Float(s.g), Float(s.b), Float(w)) }
        for _ in 0..<1_024 {
            let sunDepth = 30 * pow(r(), 2), sunChord = sunDepth + 30 * pow(r(), 2)
            let chord = 30 * pow(r(), 2), depth = chord * r()
            let sun = Spectrum3(1e5, 1.05e5, 1.1e5) * r(), ambient = Spectrum3(2e3, 3e3, 5e3) * (0.2 + r())
            let l = SmokeScattering.Light(sun: sun, ambient: ambient, ambientUp: ambient * (0.5 + r()),
                                          ambientDown: ambient * (0.1 + 0.5 * r()), cosView: 2 * r() - 1,
                                          cosAxis: 2 * r() - 1, sunDepth: sunDepth, sunChord: sunChord,
                                          ambientDepth: depth, ambientChord: chord)
            let w = 0.25 + 0.55 * r()
            lights.append((l, w))
            data += [f4(l.sun, l.cosView), f4(l.ambient, l.cosAxis), f4(l.ambientUp, w),
                     f4(l.ambientDown, CloudPhase.henyeyGreenstein(l.cosView, g: g)),
                     SIMD4(Float(l.sunDepth), Float(l.sunChord), Float(l.ambientDepth), Float(l.ambientChord))]
        }
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let input = try XCTUnwrap(device.makeBuffer(bytes: data, length: 16 * data.count))
        let out = try XCTUnwrap(device.makeBuffer(length: 16 * lights.count, options: .storageModeShared))
        let cb = try XCTUnwrap(queue.makeCommandBuffer()), enc = try XCTUnwrap(cb.makeComputeCommandEncoder())
        enc.setComputePipelineState(pipeline)
        enc.setBuffer(input, offset: 0, index: 0)
        enc.setBuffer(out, offset: 0, index: 1)
        enc.setTexture(texture, index: 0)
        enc.setSamplerState(sampler, index: 0)
        enc.dispatchThreads(MTLSize(width: lights.count, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let p = out.contents().bindMemory(to: SIMD4<Float>.self, capacity: lights.count)
        var worstLR5 = 0.0, worstTable = 0.0
        for (i, (l, w)) in lights.enumerated() {
            let got = Double(p[i].y)
            let exact = SmokeScattering.source(albedo: Spectrum3(w, w, w), asymmetry: g, light: l).g / w
            let mirror = table.source(albedo: w, light: l).g / w
            let scale = 0.1 * max(l.sun.g, l.ambient.g)
            worstLR5 = max(worstLR5, abs(got - exact) / max(exact, scale))
            worstTable = max(worstTable, abs(got - mirror) / max(mirror, scale))
        }
        print(String(format: "PlumeSmokeRenderTests: the march's smoke light within %.4f of SmokeScattering's, %.4f of "
                     + "the CPU table's", worstLR5, worstTable))
        XCTAssertLessThan(worstLR5, 0.02)
        XCTAssertLessThan(worstTable, 0.005)
    }

    /// An F-1 at the pad's air (its sooty far field) and at 30 km, a mixing
    /// jet's (MODE 2; the other modes keep the self-shadow alone): at
    /// points through its near and far field, across to its edge, in
    /// directions along, across and oblique to its axis, each column is
    /// the uniform column's chord at the member's extinction there, within
    /// 1e-3 of the largest; the depths from the two ends of a line sum to
    /// its chord; and on the side a direction points to, the depth to that
    /// side is the smaller.
    func testColumnsAreTheColumnsChords() throws {
        var worst = 0.0, checked = 0
        for altitude in [0.0, 30_000] {
            let m = JetFluctuationsRenderTests.f1(altitude: altitude)
            let u = PlumeLook.perpendicular(m.axis), v = m.axis.cross(u).normalized
            let directions = [m.axis, u, v, (m.axis + u * 0.4).normalized, (u * 0.3 - v + m.axis * 0.8).normalized,
                              (m.axis * 0.99 + v * 0.1).normalized]
            var cases: [(Vec3, Vec3)] = []
            for x in [12.0, 40, 90, 160] {
                for q in [0.05, 0.4, 0.8, 0.98] {
                    for a in [0.3, 2.1, 4.0] {
                        let r = q * m.radius(atX: x)
                        let p = m.centre(atX: x) + u * (r * cos(a)) + v * (r * sin(a))
                        for d in directions { cases += [(p, d), (p, d * -1)] }
                    }
                }
            }
            let gpu = try gpuColumns(m, cases)
            for i in stride(from: 0, to: cases.count, by: 2) {
                let (p, d) = cases[i], sigma = gpu[i].extinction
                guard sigma > 1e-4 else { continue }
                let x = (p - m.exit).dot(m.axis), radial = p - m.centre(atX: x)
                let big = m.radius(atX: x), r = radial.length, qq = min(r / big, 1)
                let lp = d - m.axis * d.dot(m.axis), sa = lp.length
                let c = r > 1e-6 && sa > 1e-6 ? radial.dot(lp) / (r * sa) : 0
                let across = max(1 - qq * qq * (1 - c * c), 0).squareRoot(), unit = 0.7 * sigma * big
                let expected = [unit * (across - qq * c) / max(sa, 0.15), unit * 2 * across / max(sa, 0.15),
                                unit * (across - qq * c), unit * 2 * across]
                let got = gpu[i].columns, back = gpu[i + 1].columns
                let scale = max(expected[1], 1e-6)
                for k in 0..<4 { worst = max(worst, abs(Double(got[k]) - expected[k]) / scale) }
                // From both ends: the sun's and the ambient's depths sum to their chords.
                worst = max(worst, abs(Double(got.x + back.x - got.y)) / scale,
                            abs(Double(got.z + back.z - got.w)) / scale)
                if c > 0.2 && qq > 0.3 {
                    XCTAssertLessThan(got.z, back.z, "the side the axis points to is the nearer")
                }
                checked += 1
            }
        }
        print(String(format: "PlumeSmokeRenderTests: %d columns, within %.2e of their chords", checked, worst))
        XCTAssertGreaterThan(checked, 400)
        XCTAssertLessThan(worst, 1e-3)
    }
}
