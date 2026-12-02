import AppKit
import Metal
import QuartzCore
import simd

struct TerrainBaseVertices {
    let buffer: MTLBuffer
    let offset: UInt32
}

final class GPUMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int

    let primitive: MTLPrimitiveType
    let indexType: MTLIndexType

    init?(_ entry: MeshEntry, device: MTLDevice, indices sharedIndices: MTLBuffer?) {
        guard entry.triangles > 0 else { return nil }
        let vertexBuffer: MTLBuffer?
        if let words = entry.terrainWords {
            vertexBuffer = device.makeBuffer(bytes: words, length: words.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        } else if let data = entry.data, data.isValidForUpload {
            let vertices = data.vertices
            vertexBuffer = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Vertex3D>.stride, options: .storageModeShared)
        } else { return nil }
        let indexBuffer: MTLBuffer?
        if let sharedIndices { indexBuffer = sharedIndices }
        else if let indices = entry.data?.indices, !indices.isEmpty {
            indexBuffer = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        } else { return nil }
        let count = entry.sharedTerrainIndices ? TerrainTile.stripIndices.count : entry.triangles * 3
        let stride = sharedIndices == nil ? MemoryLayout<UInt32>.stride : MemoryLayout<UInt16>.stride
        guard let v = vertexBuffer, let i = indexBuffer, count <= i.length / stride else { return nil }
        vertices = v
        indices = i
        primitive = entry.sharedTerrainIndices ? .triangleStrip : .triangle
        indexType = sharedIndices == nil ? .uint32 : .uint16
        indexCount = count
    }
}

final class GPUSkinnedMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int

    init?(_ submesh: ModelSubmesh3D, device: MTLDevice) {
        guard !submesh.indices.isEmpty, !submesh.vertices.isEmpty,
              let v = submesh.vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
              let i = submesh.indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else { return nil }
        vertices = v
        indices = i
        indexCount = submesh.indices.count
    }
}

struct Instance3D {
    var m: M4
    var color: UInt32
    var params: UInt32
    var boneOffset: UInt32 = 0
    var boneCount: UInt32 = 0
}

struct PanelDraw {
    var instance: Instance3D
    var texture: MTLTexture
}

struct Uniforms3D {
    var viewProj = M4(diagonal: F4(1, 1, 1, 1))
    var lightViewProj = M4(diagonal: F4(1, 1, 1, 1))
    var camPos = F4(0, 0, 0, 0)
    var lightDir = F4(0, -1, 0, 0)
    var lightColor = F4(0, 0, 0, 0)
    var ambient = F4(0, 0, 0, 0)
    var fogColor = F4(0, 0, 0, 0)
    var fog = F4(0, 0, 0, 0)
    var pointPos: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    var pointColor: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
}

public struct Frame3DStats {
    public var drawCalls = 0
    public var instances = 0
    public var culled = 0
    public var triangles = 0
    public var skipped = 0
    public var gpuMs: Double = 0
    public var drawableBytes = 0
    public var drawableWaitMs: Double = 0
}

final class Metal3D {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let main: MTLRenderPipelineState
    let shadow: MTLRenderPipelineState
    let depthLess: MTLDepthStencilState
    let compareSampler: MTLSamplerState
    let memoryless: Bool
    let library: MTLLibrary

    static func supportsMemoryless(_ device: MTLDevice) -> Bool {
        if #available(macOS 10.15, *) { return device.supportsFamily(.apple1) }
        return false
    }

    static func attachmentStorage(memoryless: Bool) -> MTLStorageMode {
        if #available(macOS 11.0, *), memoryless { return .memoryless }
        return .private
    }

    private var preparingTerrain = false
    private let terrainPipelineLock = NSLock()
    private var terrainPipeline: MTLRenderPipelineState?
    var terrainMain: MTLRenderPipelineState? { terrainPipelineLock.withLock { terrainPipeline } }

    private var clearShadowPipeline: MTLRenderPipelineState?
    var shadowClear: MTLRenderPipelineState? { terrainPipelineLock.withLock { clearShadowPipeline } }
    lazy var overwriteDepth: MTLDepthStencilState? = {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .always
        descriptor.isDepthWriteEnabled = true
        return device.makeDepthStencilState(descriptor: descriptor)
    }()

    func prepareTerrainPipeline() {
        guard !preparingTerrain else { return }
        preparingTerrain = true
        let clear = MTLRenderPipelineDescriptor()
        clear.vertexFunction = library.makeFunction(name: "loom3dClearShadow")
        clear.depthAttachmentPixelFormat = .depth32Float
        device.makeRenderPipelineState(descriptor: clear) { [weak self] pipeline, _ in
            guard let self else { return }
            self.terrainPipelineLock.withLock { self.clearShadowPipeline = pipeline }
        }
        guard let vertex = library.makeFunction(name: "loom3dTerrainVertex"),
              let fragment = library.makeFunction(name: "loom3dTerrainFragment") else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.depthAttachmentPixelFormat = .depth32Float
        descriptor.rasterSampleCount = Metal3D.sampleCount
        device.makeRenderPipelineState(descriptor: descriptor) { [weak self] pipeline, _ in
            guard let self else { return }
            self.terrainPipelineLock.withLock { self.terrainPipeline = pipeline }
        }
    }

    lazy var panel: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "loom3dPanelVertex")
        d.fragmentFunction = library.makeFunction(name: "loom3dPanelFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.colorAttachments[0].isBlendingEnabled = true
        d.colorAttachments[0].sourceRGBBlendFactor = .one
        d.colorAttachments[0].sourceAlphaBlendFactor = .one
        d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Metal3D.sampleCount
        return try? device.makeRenderPipelineState(descriptor: d)
    }()
    lazy var modelMain: MTLRenderPipelineState? = {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "loom3dModelVertex")
        d.fragmentFunction = library.makeFunction(name: "loom3dModelFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Metal3D.sampleCount
        return try? device.makeRenderPipelineState(descriptor: d)
    }()
    lazy var modelShadow: MTLRenderPipelineState? = {
        let s = MTLRenderPipelineDescriptor()
        s.vertexFunction = library.makeFunction(name: "loom3dModelShadowVertex")
        s.fragmentFunction = nil
        s.depthAttachmentPixelFormat = .depth32Float
        return try? device.makeRenderPipelineState(descriptor: s)
    }()
    lazy var linearSampler: MTLSamplerState? = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: d)
    }()
    lazy var repeatSampler: MTLSamplerState? = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.sAddressMode = .repeat
        d.tAddressMode = .repeat
        return device.makeSamplerState(descriptor: d)
    }()
    lazy var whiteTexture: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var px: UInt32 = 0xFFFF_FFFF
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return t
    }()
    lazy var card: MeshEntry = MeshEntry(Primitives.card())
    static let sampleCount = 4

    static var sharedState: Metal3D?
    static var failed = false
    public static var disabled = false

    static func shared() -> Metal3D? {
        if let s = sharedState { return s }
        if failed || disabled { return nil }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { failed = true; return nil }
        do {
            var interpolation: String?
            if #available(macOS 11.0, *), device.supportsFamily(.apple7), device.supportsShaderBarycentricCoordinates {
                interpolation = "#define TERRAIN_BARYCENTRICS 1\n"
            }
            let library: MTLLibrary
            if let interpolation, let specialized = try? device.makeLibrary(source: interpolation + Metal3D.source, options: nil) {
                library = specialized
            } else {
                library = try device.makeLibrary(source: Metal3D.source, options: nil)
            }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "loom3dVertex")
            d.fragmentFunction = library.makeFunction(name: "loom3dFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.depthAttachmentPixelFormat = .depth32Float
            d.rasterSampleCount = sampleCount
            let main = try device.makeRenderPipelineState(descriptor: d)
            let s = MTLRenderPipelineDescriptor()
            s.vertexFunction = library.makeFunction(name: "loom3dShadowVertex")
            s.fragmentFunction = nil
            s.depthAttachmentPixelFormat = .depth32Float
            let shadow = try device.makeRenderPipelineState(descriptor: s)
            let ds = MTLDepthStencilDescriptor()
            ds.depthCompareFunction = .less
            ds.isDepthWriteEnabled = true
            guard let depthLess = device.makeDepthStencilState(descriptor: ds) else { failed = true; return nil }
            let sd = MTLSamplerDescriptor()
            sd.minFilter = .linear
            sd.magFilter = .linear
            sd.compareFunction = .less
            sd.sAddressMode = .clampToEdge
            sd.tAddressMode = .clampToEdge
            guard let sampler = device.makeSamplerState(descriptor: sd) else { failed = true; return nil }
            let r = Metal3D(device: device, queue: queue, main: main, shadow: shadow, depthLess: depthLess, compareSampler: sampler, memoryless: Metal3D.supportsMemoryless(device), library: library)
            sharedState = r
            return r
        } catch {
            failed = true
            return nil
        }
    }

    init(device: MTLDevice, queue: MTLCommandQueue, main: MTLRenderPipelineState, shadow: MTLRenderPipelineState, depthLess: MTLDepthStencilState, compareSampler: MTLSamplerState, memoryless: Bool, library: MTLLibrary) {
        self.library = library
        self.device = device
        self.queue = queue
        self.main = main
        self.shadow = shadow
        self.depthLess = depthLess
        self.compareSampler = compareSampler
        self.memoryless = memoryless
    }

    private var terrainIndices: MTLBuffer?
    private var quadIndices: MTLBuffer?
    var uploadedMeshBytes = 0

    func gpu(_ m: MeshEntry) -> GPUMesh? {
        if let g = m.gpu { return g }
        let needsIndices = m.sharedTerrainIndices && terrainIndices == nil
        if needsIndices {
            let indices = TerrainTile.stripIndices
            terrainIndices = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride, options: .storageModeShared)
            guard let terrainIndices else { return nil }
            uploadedMeshBytes += terrainIndices.length
        }
        if m.packedQuads && quadIndices == nil {
            let indices = TerrainTile.quadIndices
            quadIndices = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride, options: .storageModeShared)
            guard let quadIndices else { return nil }
            uploadedMeshBytes += quadIndices.length
        }
        let indices = m.sharedTerrainIndices ? terrainIndices : m.packedQuads ? quadIndices : nil
        guard let g = GPUMesh(m, device: device, indices: indices) else { return nil }
        if m.terrainUpload { m.data = nil; m.terrainWords = nil }
        uploadedMeshBytes += g.vertices.length + (indices == nil ? g.indices.length : 0)
        m.gpu = g
        return g
    }

    func gpu(_ s: ModelSubmesh3D) -> GPUSkinnedMesh? {
        if let g = s.gpu { return g }
        guard let g = GPUSkinnedMesh(s, device: device) else { return nil }
        s.gpu = g
        return g
    }

    func gpu(_ t: ModelTexture3D) -> MTLTexture? {
        if let g = t.gpu { return g }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: t.width, height: t.height, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        t.pixels.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(region: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0, withBytes: ptr, bytesPerRow: t.width * 4)
        }
        t.gpu = tex
        return tex
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { packed_float3 p; char4 n; uchar4 c; };
    struct ModelV { float4 posU; float4 normV; float4 weights; ushort4 joints; uint2 pad; };
    struct Inst { float4x4 m; uint color; uint params; uint boneOffset; uint boneCount; };
    struct U {
        float4x4 viewProj; float4x4 lightViewProj; float4 camPos; float4 lightDir; float4 lightColor; float4 ambient;
        float4 fogColor; float4 fog; float4 pointPos[4]; float4 pointColor[4];
    };
    struct VO { float4 position [[position]]; float3 world; float3 normal; float4 color; float4 lightPos; uint params [[flat]]; };

    struct TerrainV { float height; char4 n; uchar4 c; };

    struct PackedTerrainV { ushort lo, hi; packed_char3 n; packed_uchar3 c; };
    static_assert(sizeof(PackedTerrainV) == 10, "Terrain vertex layout");

    static TerrainV terrainSample(const device uint *vertices, uint vid) {
        PackedTerrainV v = reinterpret_cast<const device PackedTerrainV *>(vertices)[vid];
        return {as_type<float>(ushort2(v.lo, v.hi)), char4(v.n, 0), uchar4(v.c, 255)};
    }

    static V terrainVertex(const device V *raw, Inst i, uint vid) {
        const device uint *tile = reinterpret_cast<const device uint *>(raw) + i.boneOffset;
        TerrainV v = terrainSample(tile + 66, vid);
        V out;
        out.p = packed_float3(as_type<float>(tile[vid % 33]), v.height, as_type<float>(tile[33 + vid / 33]));
        out.n = v.n;
        out.c = v.c;
        return out;
    }

    static V terrainEdit(const device V *raw, const device V *original, Inst i, uint vid) {
        const device uint *edit = reinterpret_cast<const device uint *>(raw) + i.boneOffset;
        i.boneOffset = edit[0];
        V v = terrainVertex(original, i, vid);
        uint x = vid % 33, z = vid / 33, row = edit[1 + z], first = row & 63u, end = (row >> 6) & 63u;
        if (x >= first && x < end) {
            uint firstVertex = (33 * z + first) & ~1u;
            TerrainV updated = terrainSample(edit + (row >> 12), vid - firstVertex);
            v.p = packed_float3(v.p[0], updated.height, v.p[2]);
            v.n = updated.n;
            v.c = updated.c;
        }
        return v;
    }

    static V blockVertex(const device V *raw, uint vid) {
        const device uint *tile = reinterpret_cast<const device uint *>(raw);
        const device uint *quad = tile + 68 + (vid >> 2) * 2;
        uint coords = quad[0], face = coords >> 24, corner = vid & 3u;
        bool opposite = corner >= 2;
        uint x = (coords >> ((face == 0 ? opposite : corner == 1 || corner == 2) ? 12 : 0)) & 63u;
        uint z = (coords >> (corner == 1 || corner == 2 ? 18 : 6)) & 63u;
        uint levels = quad[1], top = levels & 2047u, bottom = (levels >> 11) & 2047u;
        const device uint *palette = tile + tile[67];
        uint color = palette[3 * top + (face == 0 ? 1 : 2)], level = (levels >> (24 + corner * 2)) & 3u;
        uint normal = face == 0 ? 0x7f00u : face == 1 ? 0x7fu : face == 2 ? 0x81u : face == 3 ? 0x7f0000u : 0x810000u;
        V out;
        out.p = packed_float3(as_type<float>(tile[x]), as_type<float>(palette[3 * (opposite ? bottom : top)]), as_type<float>(tile[33 + z]));
        out.n = as_type<char4>(normal);
        out.c = as_type<uchar4>((color & 0xffffffu) | (((tile[66] >> (level * 8)) & 255u) << 24));
        return out;
    }

    static V sceneVertex(const device V *vertices, const device V *original, Inst i, uint vid) {
        if ((i.params & (1u << 25)) != 0u) { return terrainEdit(vertices, original, i, vid); }
        if ((i.params & 64u) != 0u) { return terrainVertex(vertices, i, vid); }
        if ((i.params & (1u << 24)) != 0u) { return blockVertex(vertices, vid); }
        return vertices[vid];
    }

    static VO loom3dMake(V v, Inst i, constant U &u) {
        float4 w = i.m * float4(float3(v.p), 1.0);
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        float3 n = float3(v.n.xyz) / 127.0;
        VO o;
        o.position = u.viewProj * w;
        o.world = w.xyz;
        o.normal = float3x3(c0, c1, c2) * (n / s2);
        float4 vc = float4(v.c) / 255.0;
        float4 ic = unpack_unorm4x8_to_float(i.color);
        o.color = float4(vc.rgb * ic.rgb, vc.a);
        o.lightPos = u.lightViewProj * w;
        o.params = i.params;
        return o;
    }

    vertex VO loom3dVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        return loom3dMake(sceneVertex(verts, original, i, vid), i, u);
    }

    vertex float4 loom3dShadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device V *original [[buffer(3)]]) {
        Inst i = inst[iid];
        if ((i.params & 4u) == 0u) { return float4(0.0, 0.0, -2.0, 1.0); }
        float3 p = float3(sceneVertex(verts, original, i, vid).p);
        return u.lightViewProj * (i.m * float4(p, 1.0));
    }

    vertex float4 loom3dClearShadow(uint vid [[vertex_id]]) {
        return float4(vid == 1 ? 3 : -1, vid == 2 ? 3 : -1, 1, 1);
    }

    static float3 loom3dShade(VO in, float3 base, float ao, constant U &u, depth2d<float> shadowMap, sampler ss) {
        uint mat = in.params & 3u;
        float3 col;
        if (mat == 0u) {
            col = base;
        } else {
            float3 N = normalize(in.normal);
            float3 L = -u.lightDir.xyz;
            float ndl = max(dot(N, L), 0.0);
            float sh = 1.0;
            if (u.lightDir.w > 0.5 && (in.params & 8u) != 0u && ndl > 0.0) {
                float3 p = in.lightPos.xyz / in.lightPos.w;
                float2 uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
                if (all(uv > float2(0.0)) && all(uv < float2(1.0)) && p.z < 1.0) {
                    float bias = 0.0015;
                    float2 t = float2(1.0 / u.fog.w);
                    sh = 0.25 * (shadowMap.sample_compare(ss, uv + float2(-0.5, -0.5) * t, p.z - bias)
                               + shadowMap.sample_compare(ss, uv + float2(0.5, -0.5) * t, p.z - bias)
                               + shadowMap.sample_compare(ss, uv + float2(-0.5, 0.5) * t, p.z - bias)
                               + shadowMap.sample_compare(ss, uv + float2(0.5, 0.5) * t, p.z - bias));
                }
            }
            float hemi = 0.8 + 0.2 * N.y;
            float3 lit = u.ambient.rgb * hemi * ao + u.lightColor.rgb * ndl * mix(0.35, 1.0, sh) * mix(0.75, 1.0, ao);
            int count = int(u.ambient.w);
            for (int k = 0; k < count; k++) {
                float3 d = u.pointPos[k].xyz - in.world;
                float dist = length(d);
                float att = saturate(1.0 - dist / u.pointPos[k].w);
                lit += u.pointColor[k].rgb * max(dot(N, d / max(dist, 1e-4)), 0.0) * att * att;
            }
            col = base * lit;
            if (mat == 2u) {
                float rough = float((in.params >> 8) & 255u) / 255.0;
                float metal = float((in.params >> 16) & 255u) / 255.0;
                float3 V = normalize(u.camPos.xyz - in.world);
                float3 H = normalize(V + L);
                float shin = exp2(10.0 * (1.0 - rough) + 1.0);
                float spec = pow(max(dot(N, H), 0.0), shin) * (shin + 8.0) / 25.0 * ndl * sh;
                float3 F0 = mix(float3(0.04), base, metal);
                float3 F = F0 + (1.0 - F0) * pow(1.0 - max(dot(N, V), 0.0), 5.0) * (1.0 - rough) * 0.5;
                col = base * (1.0 - metal) * lit + F * (spec * u.lightColor.rgb + u.ambient.rgb * 0.5 * ao);
            }
        }
        if (u.fog.z > 0.5) {
            float d = distance(u.camPos.xyz, in.world);
            float f = saturate((d - u.fog.x) / max(u.fog.y - u.fog.x, 1e-3));
            col = mix(col, u.fogColor.rgb, f);
        }
        return col;
    }

    fragment float4 loom3dFragment(VO in [[stage_in]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        return float4(loom3dShade(in, in.color.rgb, in.color.a, u, shadowMap, ss), 1.0);
    }

    #ifdef TERRAIN_BARYCENTRICS
    struct TerrainOut {
        float4 position [[position]];
        uint instance [[flat]];
    };

    vertex TerrainOut loom3dTerrainVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]]) {
        Inst i = inst[iid];
        TerrainOut o;
        o.position = u.viewProj * (i.m * float4(float3(terrainVertex(verts, i, vid).p), 1));
        o.instance = iid;
        return o;
    }

    fragment float4 loom3dTerrainFragment(TerrainOut in [[stage_in]], uint primitive [[primitive_id]],
            float3 weight [[barycentric_coord]],
            constant U &u [[buffer(0)]], const device V *verts [[buffer(1)]], const device Inst *instances [[buffer(2)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]]) {
        Inst i = instances[in.instance];
        uint x = (primitive / 512) * 8 + (primitive % 16) / 2, z = primitive / 16 % 32;
        uint base = z * 33 + x;
        bool upper = (primitive & 1) != 0;
        const device uint *tile = reinterpret_cast<const device uint *>(verts) + i.boneOffset;
        const device uint *vertices = tile + 66;
        TerrainV a = terrainSample(vertices, base + (upper ? 33 : 0));
        TerrainV b = terrainSample(vertices, base + (upper ? 34 : 33));
        TerrainV c = terrainSample(vertices, base + 1);
        float2 low = float2(as_type<float>(tile[x]), as_type<float>(tile[33 + z]));
        float2 high = float2(as_type<float>(tile[x + 1]), as_type<float>(tile[34 + z]));
        float2 xz = mix(low, high, upper ? float2(1 - weight.x, 1 - weight.z) : weight.zy);
        float3 p = float3(xz.x, a.height * weight.x + b.height * weight.y + c.height * weight.z, xz.y);
        float3 n = (float3(a.n.xyz) * weight.x + float3(b.n.xyz) * weight.y + float3(c.n.xyz) * weight.z) / 127.0;
        float4 vc = (float4(a.c) * weight.x + float4(b.c) * weight.y + float4(c.c) * weight.z) / 255.0;
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        VO v;
        if ((i.params & 128u) != 0u) {
            v.world = p;
            v.normal = n;
        } else {
            v.world = (i.m * float4(p, 1)).xyz;
            v.normal = float3x3(c0, c1, c2) * (n / s2);
        }
        v.lightPos = u.lightViewProj * float4(v.world, 1);
        v.params = i.params;
        return float4(loom3dShade(v, vc.rgb * unpack_unorm4x8_to_float(i.color).rgb, vc.a, u, shadowMap, ss), 1);
    }
    #endif

    struct PO { float4 position [[position]]; float3 world; float3 normal; float4 color; float4 lightPos; uint params [[flat]]; float2 uv; };

    vertex PO loom3dPanelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device V *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]]) {
        V v = verts[vid];
        VO b = loom3dMake(v, inst[iid], u);
        PO o;
        o.position = b.position; o.world = b.world; o.normal = b.normal; o.color = b.color; o.lightPos = b.lightPos; o.params = b.params;
        o.uv = float2(float(v.p[0]) + 0.5, 0.5 - float(v.p[1]));
        return o;
    }

    fragment float4 loom3dPanelFragment(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> panel [[texture(1)]], sampler ls [[sampler(1)]]) {
        float4 t = panel.sample(ls, in.uv);
        if (t.a < 0.004) { discard_fragment(); }
        VO v;
        v.position = in.position; v.world = in.world; v.normal = front ? in.normal : -in.normal; v.color = in.color; v.lightPos = in.lightPos; v.params = in.params;
        float3 col = loom3dShade(v, t.rgb / t.a * in.color.rgb, 1.0, u, shadowMap, ss);
        return float4(col * t.a, t.a);
    }

    static float4x4 loom3dSkinMatrix(ModelV v, Inst i, const device float4x4 *bones) {
        uint maxJ = i.boneCount - 1u;
        return bones[i.boneOffset + min(uint(v.joints.x), maxJ)] * v.weights.x
             + bones[i.boneOffset + min(uint(v.joints.y), maxJ)] * v.weights.y
             + bones[i.boneOffset + min(uint(v.joints.z), maxJ)] * v.weights.z
             + bones[i.boneOffset + min(uint(v.joints.w), maxJ)] * v.weights.w;
    }

    vertex PO loom3dModelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        ModelV v = verts[vid];
        Inst i = inst[iid];
        float3 lp = v.posU.xyz;
        float3 ln = v.normV.xyz;
        if (i.boneCount > 0u) {
            float4x4 s = loom3dSkinMatrix(v, i, bones);
            lp = (s * float4(lp, 1.0)).xyz;
            ln = float3x3(s[0].xyz, s[1].xyz, s[2].xyz) * ln;
        }
        float4 w = i.m * float4(lp, 1.0);
        float3 c0 = i.m[0].xyz, c1 = i.m[1].xyz, c2 = i.m[2].xyz;
        float3 s2 = max(float3(dot(c0, c0), dot(c1, c1), dot(c2, c2)), float3(1e-8));
        PO o;
        o.position = u.viewProj * w;
        o.world = w.xyz;
        o.normal = float3x3(c0, c1, c2) * (ln / s2);
        o.color = unpack_unorm4x8_to_float(i.color);
        o.lightPos = u.lightViewProj * w;
        o.params = i.params;
        o.uv = float2(v.posU.w, 1.0 - v.normV.w);
        return o;
    }

    vertex float4 loom3dModelShadowVertex(uint vid [[vertex_id]], uint iid [[instance_id]], const device ModelV *verts [[buffer(0)]], const device Inst *inst [[buffer(1)]], constant U &u [[buffer(2)]], const device float4x4 *bones [[buffer(3)]]) {
        Inst i = inst[iid];
        if ((i.params & 4u) == 0u) { return float4(0.0, 0.0, -2.0, 1.0); }
        ModelV v = verts[vid];
        float3 lp = v.posU.xyz;
        if (i.boneCount > 0u) {
            float4x4 s = loom3dSkinMatrix(v, i, bones);
            lp = (s * float4(lp, 1.0)).xyz;
        }
        return u.lightViewProj * (i.m * float4(lp, 1.0));
    }

    fragment float4 loom3dModelFragment(PO in [[stage_in]], bool front [[front_facing]], constant U &u [[buffer(0)]], depth2d<float> shadowMap [[texture(0)]], sampler ss [[sampler(0)]], texture2d<float> albedo [[texture(1)]], sampler ms [[sampler(1)]]) {
        float3 base = in.color.rgb;
        if ((in.params & 16u) != 0u) {
            float4 t = albedo.sample(ms, in.uv);
            base *= t.rgb;
        }
        VO v;
        v.position = in.position;
        v.world = in.world;
        v.normal = (front || (in.params & 32u) == 0u) ? in.normal : -in.normal;
        v.color = in.color;
        v.lightPos = in.lightPos;
        v.params = in.params;
        return float4(loom3dShade(v, base, 1.0, u, shadowMap, ss), 1.0);
    }
    """
}

private struct ModelBatch {
    let submesh: ModelSubmesh3D
    let texture: ModelTexture3D?
    let material: ModelMaterial3D
    var doubleSided: Bool { material.isDoubleSided }
    var start = 0
    var count = 0
}

private struct ModelAssetDraw {
    let batches: Range<Int>
    var count = 0
}

final class SceneRenderer {
    let metal: Metal3D
    let layer = CAMetalLayer()
    static let framesInFlight = 3
    var buffers: [MTLBuffer] = []
    var instanceCapacity = 0
    var boneBuffers: [MTLBuffer] = []
    var boneCapacity = 0
    var frame = 0
    let inFlight = DispatchSemaphore(value: SceneRenderer.framesInFlight)
    var msaaColor: MTLTexture?
    var msaaDepth: MTLTexture?
    var shadowMap: MTLTexture?
    var shadowSize = 0
    let pass = MTLRenderPassDescriptor()
    let shadowPass = MTLRenderPassDescriptor()
    private let terrainShadows = TerrainShadows()
    private var cullCamera: M4?
    private var cullMargin: Float = 0
    var stats = Frame3DStats()
    var lastGPUMs: Double = 0
    private var visiblePrimitives: [Node3D] = []
    private var shadowFringe: [Node3D] = []
    private var visibleModels: [(node: Node3D, assetDraw: Int, instance: Int)] = []
    private var modelBatches: [ModelBatch] = []
    private var modelAssetDraws: [ModelAssetDraw] = []
    private var modelAssetDrawIndex: [ObjectIdentifier: Int] = [:]
    static let uniformBytes = 512
    static let instanceStride = MemoryLayout<Instance3D>.stride
    static let boneStride = MemoryLayout<M4>.stride
    private static let maxModelInstances = 65_536
    private static let maxBoneMatrices = 65_536

    init?() {
        guard let m = Metal3D.shared() else { return nil }
        metal = m
        layer.device = m.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        if #available(macOS 10.13.2, *) { layer.maximumDrawableCount = SceneRenderer.framesInFlight }
        layer.allowsNextDrawableTimeout = true
        layer.isOpaque = false
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "contentsScale": NSNull()]
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth = 1
    }

    func resize(_ size: CGSize, scale: CGFloat, textureCap: Int) -> CGSize {
        guard size.width >= 1, size.width <= 16_384,
              size.height >= 1, size.height <= 16_384 else { return .zero }
        var s = scale.isFinite ? min(max(1, scale), 8) : 1
        let perPixel = 4 * SceneRenderer.framesInFlight + (metal.memoryless ? 0 : 8 * Metal3D.sampleCount)
        let bytes = Double(size.width * size.height) * Double(perPixel)
        let budget = Double(max(1 << 20, textureCap - shadowSize * shadowSize * 4))
        if bytes * Double(s * s) > budget { s = CGFloat((budget / bytes).squareRoot()) }
        let drawable = CGSize(width: min(16_384, max(1, floor(size.width * s))),
                              height: min(16_384, max(1, floor(size.height * s))))
        if layer.contentsScale != s { layer.contentsScale = s }
        if layer.drawableSize != drawable {
            layer.drawableSize = drawable
            msaaColor = nil
            msaaDepth = nil
        }
        if msaaColor == nil {
            let w = Int(drawable.width), h = Int(drawable.height)
            let c = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            c.textureType = .type2DMultisample
            c.sampleCount = Metal3D.sampleCount
            c.usage = .renderTarget
            c.storageMode = Metal3D.attachmentStorage(memoryless: metal.memoryless)
            msaaColor = metal.device.makeTexture(descriptor: c)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            d.textureType = .type2DMultisample
            d.sampleCount = Metal3D.sampleCount
            d.usage = .renderTarget
            d.storageMode = Metal3D.attachmentStorage(memoryless: metal.memoryless)
            msaaDepth = metal.device.makeTexture(descriptor: d)
        }
        stats.drawableBytes = Int(drawable.width * drawable.height) * perPixel + shadowSize * shadowSize * 4
        return drawable
    }

    func ensureShadowMap(_ size: Int) {
        guard shadowSize != size || shadowMap == nil else { return }
        terrainShadows.invalidate()
        if size == 0 { shadowMap = nil; shadowSize = 0; return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: size, height: size, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        shadowMap = metal.device.makeTexture(descriptor: d)
        shadowSize = size
    }

    func ensureCapacity(_ n: Int) -> Bool {
        guard n > instanceCapacity || buffers.isEmpty else { return true }
        let c = max(n, instanceCapacity * 2, 256)
        let length = SceneRenderer.uniformBytes + c * SceneRenderer.instanceStride
        let made = (0..<SceneRenderer.framesInFlight).compactMap { _ in metal.device.makeBuffer(length: length, options: .storageModeShared) }
        guard made.count == SceneRenderer.framesInFlight else { return false }
        buffers = made
        instanceCapacity = c
        return true
    }

    func ensureBoneCapacity(_ n: Int) -> Bool {
        guard n > 0 else { return true }
        guard n <= Self.maxBoneMatrices else { return false }
        guard n > boneCapacity || boneBuffers.isEmpty else { return true }
        let c = min(Self.maxBoneMatrices, max(n, boneCapacity * 2, 256))
        let length = c * SceneRenderer.boneStride
        let made = (0..<SceneRenderer.framesInFlight).compactMap { _ in metal.device.makeBuffer(length: length, options: .storageModeShared) }
        guard made.count == SceneRenderer.framesInFlight else { return false }
        boneBuffers = made
        boneCapacity = c
        return true
    }

    private static func multiplyColor(_ a: UInt32, _ b: UInt32) -> UInt32 {
        if a == 0xFFFF_FFFF { return b }
        if b == 0xFFFF_FFFF { return a }
        let r = ((a & 255) * (b & 255)) / 255
        let g = (((a >> 8) & 255) * ((b >> 8) & 255)) / 255
        let bl = (((a >> 16) & 255) * ((b >> 16) & 255)) / 255
        let al = (((a >> 24) & 255) * ((b >> 24) & 255)) / 255
        return r | (g << 8) | (bl << 16) | (al << 24)
    }

    func draw(_ scene: Scene3DModel, uniforms: inout Uniforms3D, planes: [F4], clear: MTLClearColor, shadows: Bool, triangleCap: Int, panels: [PanelDraw] = [], snapshot: MTLTexture? = nil) -> Bool {
        let nodes = scene.nodes
        if scene.batchesDirty { scene.rebuildBatches(); terrainShadows.invalidate() }
        visiblePrimitives.removeAll(keepingCapacity: true)
        shadowFringe.removeAll(keepingCapacity: true)
        visibleModels.removeAll(keepingCapacity: true)
        modelBatches.removeAll(keepingCapacity: true)
        modelAssetDraws.removeAll(keepingCapacity: true)
        modelAssetDrawIndex.removeAll(keepingCapacity: true)

        var visible = 0, culled = 0, triangles = 0
        var fringeTriangles = 0
        var totalModelInstances = 0
        var totalBones = 0
        let batchCount = scene.batches.count
        for b in 0..<batchCount {
            scene.batches[b].count = 0
            scene.batches[b].mainCount = 0
            scene.batches[b].shadowDirty = false
        }
        let margin: Float = shadows ? 2 : 0
        let reuseCull = !scene.hasCrossAttachments && cullMargin == margin && cullCamera.map { simd_equal($0, uniforms.viewProj) } == true
        cullCamera = scene.hasCrossAttachments ? nil : uniforms.viewProj
        cullMargin = margin
        guard planes.count == 6 else { return false }
        planes.withUnsafeBufferPointer { p in
            let pp = p.baseAddress!
            for n in nodes where n.hasBounds && n.visible {
                if n.batch >= 0 {
                    var fringe = false
                    if n.meshFlags != 0 {
                        if !reuseCull || n.terrainVisibility == .unknown {
                            n.terrainVisibility = TerrainVisibility(planes: planes, lo: n.lo, hi: n.hi, margin: margin)
                        }
                        if n.terrainVisibility == .hidden { culled += 1; continue }
                        fringe = n.terrainVisibility == .shadow
                    } else if !M3D.boxVisible(pp, n.lo, n.hi, margin: margin) { culled += 1; continue }
                    let t = scene.batches[n.batch].mesh.triangles
                    if triangles + t > triangleCap { culled += 1; continue }
                    triangles += t
                    scene.batches[n.batch].count += 1
                    if fringe {
                        shadowFringe.append(n)
                        scene.batches[n.batch].mainCount -= 1
                        fringeTriangles += t
                    } else {
                        visiblePrimitives.append(n)
                    }
                    visible += 1
                } else if n.kind == .model, let asset = n.modelAsset {
                    if !M3D.boxVisible(pp, n.lo, n.hi, margin: margin) { culled += 1; continue }
                    let t = asset.totalTriangles
                    let jointCount = asset.skeleton?.joints.count ?? 0
                    guard t <= triangleCap - triangles,
                          asset.submeshes.count <= Self.maxModelInstances - totalModelInstances,
                          jointCount <= Self.maxBoneMatrices - totalBones else { culled += 1; continue }
                    triangles += t
                    totalModelInstances += asset.submeshes.count
                    totalBones += jointCount
                    let id = ObjectIdentifier(asset)
                    let draw: Int
                    if let index = modelAssetDrawIndex[id] {
                        draw = index
                    } else {
                        draw = modelAssetDraws.count
                        modelAssetDrawIndex[id] = draw
                        let start = modelBatches.count
                        for sub in asset.submeshes {
                            let mat = asset.material(at: sub.materialIndex)
                            let tex = asset.textures.indices.contains(mat.textureIndex) ? asset.textures[mat.textureIndex] : nil
                            modelBatches.append(ModelBatch(submesh: sub, texture: tex, material: mat))
                        }
                        modelAssetDraws.append(ModelAssetDraw(batches: start..<modelBatches.count))
                    }
                    visibleModels.append((n, draw, modelAssetDraws[draw].count))
                    modelAssetDraws[draw].count += 1
                }
            }
        }

        let neededInstances = visible + totalModelInstances + panels.count
        guard ensureCapacity(max(neededInstances, scene.authoredNodes.count + panels.count)) else { return false }
        guard ensureBoneCapacity(totalBones) else { return false }
        guard inFlight.wait(timeout: .now()) == .success else { stats.skipped += 1; return false }
        let slot = frame % buffers.count
        let buffer = buffers[slot]
        let boneBuffer = totalBones > 0 ? boneBuffers[slot % boneBuffers.count] : nil
        frame += 1

        var start = 0
        for b in 0..<batchCount {
            scene.batches[b].start = start
            scene.batches[b].mainCount += scene.batches[b].count
            start += scene.batches[b].count
            scene.batches[b].count = 0
        }
        for draw in modelAssetDraws {
            for b in draw.batches {
                modelBatches[b].start = start
                modelBatches[b].count = draw.count
                start += draw.count
            }
        }
        let panelStart = start

        guard panelStart + panels.count <= instanceCapacity,
              buffer.length >= SceneRenderer.uniformBytes,
              instanceCapacity <= (buffer.length - SceneRenderer.uniformBytes) / SceneRenderer.instanceStride,
              totalBones <= (boneBuffer?.length ?? 0) / SceneRenderer.boneStride else {
            inFlight.signal()
            return false
        }
        let base = buffer.contents()
        base.storeBytes(of: uniforms, as: Uniforms3D.self)
        let out = (base + SceneRenderer.uniformBytes).bindMemory(to: Instance3D.self, capacity: instanceCapacity)
        let placed = visiblePrimitives.count + shadowFringe.count
        func writeInstance(_ n: Node3D) {
            let k = scene.batches[n.batch].start + scene.batches[n.batch].count
            scene.batches[n.batch].count += 1
            let params = UInt32(n.material) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | UInt32(n.roughness) << 8 | UInt32(n.metalness) << 16
            let flags = n.meshFlags
            let identity: UInt32 = flags & 64 != 0 && simd_equal(n.instance, M3D.identity) ? 128 : 0
            out[k] = Instance3D(m: n.instance, color: n.color, params: params | flags | identity, boneOffset: n.meshOffset)
        }

        for n in visiblePrimitives { writeInstance(n) }
        for n in shadowFringe { writeInstance(n) }

        let boneOut = boneBuffer?.contents().bindMemory(to: M4.self, capacity: max(1, boneCapacity))
        var boneCursor: UInt32 = 0
        var placedModels = 0
        for entry in visibleModels {
            let n = entry.node
            guard let asset = n.modelAsset else { continue }
            var nodeBoneOffset: UInt32 = 0
            var nodeBoneCount: UInt32 = 0
            if let skel = asset.skeleton, !skel.joints.isEmpty, let boneOut {
                n.ensurePoseEvaluated()
                let jc = skel.joints.count
                nodeBoneOffset = boneCursor
                nodeBoneCount = UInt32(jc)
                if let player = n.animPlayer, player.skinMatrices.count == jc {
                    player.skinMatrices.withUnsafeBufferPointer { src in
                        if let srcBase = src.baseAddress {
                            boneOut.advanced(by: Int(boneCursor)).update(from: srcBase, count: jc)
                        }
                    }
                } else {
                    for j in 0 ..< jc {
                        boneOut[Int(boneCursor) + j] = M3D.identity
                    }
                }
                boneCursor += UInt32(jc)
            }
            for b in modelAssetDraws[entry.assetDraw].batches {
                let batch = modelBatches[b]
                let mat = batch.material
                let k = batch.start + entry.instance
                let matKind: UInt8 = n.hasMaterialOverride ? n.material : mat.materialKind
                let rough: UInt8 = n.hasMaterialOverride ? n.roughness : mat.roughness
                let metalVal: UInt8 = n.hasMaterialOverride ? n.metalness : mat.metalness
                let tint = n.hasColorOverride ? Self.multiplyColor(mat.packedColor, n.color) : mat.packedColor
                let hasTexFlag: UInt32 = batch.texture != nil ? 16 : 0
                let doubleSidedFlag: UInt32 = mat.isDoubleSided ? 32 : 0
                let params = UInt32(matKind) | (n.castShadow ? 4 : 0) | (n.receiveShadow ? 8 : 0) | hasTexFlag | doubleSidedFlag | UInt32(rough) << 8 | UInt32(metalVal) << 16
                let useBones = batch.submesh.isSkinned ? nodeBoneCount : 0
                out[k] = Instance3D(m: n.instance, color: tint, params: params, boneOffset: nodeBoneOffset, boneCount: useBones)
                placedModels += 1
            }
        }

        for (i, p) in panels.enumerated() { out[panelStart + i] = p.instance }
        let card = panels.isEmpty ? nil : metal.gpu(metal.card)
        guard let commands = metal.queue.makeCommandBuffer() else { inFlight.signal(); return false }
        var calls = 0
        var shadowRect: TerrainShadowRect?
        let clearPipeline = scene.terrains.isEmpty ? nil : metal.shadowClear
        if shadows && placed > 0 && shadowMap != nil && !scene.hasTerrainWork && !scene.terrains.isEmpty && visibleModels.isEmpty && panels.isEmpty
            && !visiblePrimitives.contains(where: { $0.deformedMesh != nil }) && clearPipeline != nil && metal.overwriteDepth != nil {
            shadowRect = terrainShadows.update(main: visiblePrimitives, fringe: shadowFringe, light: uniforms.lightViewProj, size: shadowSize, scene: scene)
        } else {
            terrainShadows.invalidate()
        }
        if shadows, shadowRect?.empty != true, let map = shadowMap, placed > 0 || placedModels > 0 || card != nil {
            shadowPass.depthAttachment.texture = map
            shadowPass.depthAttachment.loadAction = shadowRect == nil ? .clear : .load
            if let enc = commands.makeRenderCommandEncoder(descriptor: shadowPass) {
                if let rect = shadowRect, let clearPipeline {
                    enc.setScissorRect(MTLScissorRect(x: rect.lo.x, y: rect.lo.y, width: rect.hi.x - rect.lo.x, height: rect.hi.y - rect.lo.y))
                    enc.setRenderPipelineState(clearPipeline)
                    enc.setDepthStencilState(metal.overwriteDepth)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    calls += 1
                }
                enc.setDepthStencilState(metal.depthLess)
                enc.setFrontFacing(.counterClockwise)
                enc.setDepthBias(2, slopeScale: 2.5, clamp: 0.02)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(buffer, offset: 0, index: 3)
                if placed > 0 {
                    enc.setRenderPipelineState(metal.shadow)
                    enc.setCullMode(.back)
                    for b in scene.batches where b.count > 0 && (shadowRect == nil || b.shadowDirty) {
                        guard let g = metal.gpu(b.mesh) else { continue }
                        if let original = b.mesh.terrainBase { enc.setVertexBuffer(original.buffer, offset: 0, index: 3) }
                        enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                        enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                        enc.drawIndexedPrimitives(type: g.primitive, indexCount: g.indexCount, indexType: g.indexType, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.count)
                        calls += 1
                    }
                }
                if placedModels > 0, let mShadow = metal.modelShadow {
                    enc.setRenderPipelineState(mShadow)
                    enc.setVertexBuffer(boneBuffer ?? buffer, offset: 0, index: 3)
                    for b in modelBatches where b.count > 0 {
                        guard let g = metal.gpu(b.submesh) else { continue }
                        enc.setCullMode(b.doubleSided ? .none : .back)
                        enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                        enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                        enc.drawIndexedPrimitives(type: .triangle, indexCount: g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.count)
                        calls += 1
                    }
                }
                if let g = card {
                    enc.setRenderPipelineState(metal.shadow)
                    enc.setCullMode(.none)
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + panelStart * SceneRenderer.instanceStride, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: panels.count)
                    calls += 1
                }
                enc.endEncoding()
            } else {
                terrainShadows.invalidate()
            }
        }
        let waitStart = CACurrentMediaTime()
        let drawable = snapshot == nil ? layer.nextDrawable() : nil
        stats.drawableWaitMs = (CACurrentMediaTime() - waitStart) * 1000
        guard let target = snapshot ?? drawable?.texture else {
            let s = inFlight
            commands.addCompletedHandler { _ in s.signal() }
            commands.commit()
            stats.skipped += 1
            return false
        }
        pass.colorAttachments[0].texture = msaaColor
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].clearColor = clear
        pass.depthAttachment.texture = msaaDepth
        if let enc = commands.makeRenderCommandEncoder(descriptor: pass) {
            if placed > 0 {
                enc.setRenderPipelineState(metal.main)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.back)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(buffer, offset: 0, index: 3)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                let terrainPipeline = scene.terrains.isEmpty ? nil : metal.terrainMain
                var drawingTerrain = false
                for b in scene.batches where b.mainCount > 0 {
                    let needsTerrain = b.mesh.sharedTerrainIndices && b.mesh.terrainBase == nil && terrainPipeline != nil
                    if needsTerrain != drawingTerrain {
                        drawingTerrain = needsTerrain
                        enc.setRenderPipelineState(drawingTerrain ? terrainPipeline! : metal.main)
                    }
                    guard let g = metal.gpu(b.mesh) else { continue }
                    if let original = b.mesh.terrainBase { enc.setVertexBuffer(original.buffer, offset: 0, index: 3) }
                    if drawingTerrain {
                        enc.setFragmentBuffer(g.vertices, offset: 0, index: 1)
                        enc.setFragmentBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 2)
                    }
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                    enc.drawIndexedPrimitives(type: g.primitive, indexCount: g.indexCount, indexType: g.indexType, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.mainCount)
                    calls += 1
                }
            }
            if placedModels > 0, let mMain = metal.modelMain, let sampler = metal.repeatSampler {
                enc.setRenderPipelineState(mMain)
                enc.setDepthStencilState(metal.depthLess)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setVertexBuffer(boneBuffer ?? buffer, offset: 0, index: 3)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                enc.setFragmentSamplerState(sampler, index: 1)
                let fallbackTex = metal.whiteTexture
                for b in modelBatches where b.count > 0 {
                    guard let g = metal.gpu(b.submesh) else { continue }
                    enc.setCullMode(b.doubleSided ? .none : .back)
                    enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + b.start * SceneRenderer.instanceStride, index: 1)
                    let tex = b.texture.flatMap { metal.gpu($0) } ?? fallbackTex
                    enc.setFragmentTexture(tex, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: b.count)
                    calls += 1
                }
            }
            if let g = card, let pipeline = metal.panel {
                enc.setRenderPipelineState(pipeline)
                enc.setDepthStencilState(metal.depthLess)
                enc.setCullMode(.none)
                enc.setFrontFacing(.counterClockwise)
                enc.setVertexBuffer(buffer, offset: 0, index: 2)
                enc.setFragmentBuffer(buffer, offset: 0, index: 0)
                enc.setFragmentTexture(shadowMap, index: 0)
                enc.setFragmentSamplerState(metal.compareSampler, index: 0)
                enc.setFragmentSamplerState(metal.linearSampler, index: 1)
                enc.setVertexBuffer(g.vertices, offset: 0, index: 0)
                for (i, p) in panels.enumerated() {
                    enc.setVertexBuffer(buffer, offset: SceneRenderer.uniformBytes + (panelStart + i) * SceneRenderer.instanceStride, index: 1)
                    enc.setFragmentTexture(p.texture, index: 1)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: g.indexCount, indexType: .uint32, indexBuffer: g.indices, indexBufferOffset: 0, instanceCount: 1)
                    calls += 1
                }
            }
            enc.endEncoding()
        }
        let s = inFlight
        commands.addCompletedHandler { [weak self] cb in
            if #available(macOS 10.15, *), cb.gpuEndTime > cb.gpuStartTime { self?.lastGPUMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000 }
            s.signal()
        }
        if let drawable { commands.present(drawable) }
        commands.commit()
        if snapshot != nil {
            commands.waitUntilCompleted()
            guard commands.status == .completed else { return false }
        }
        stats.drawCalls = calls
        stats.instances = placed + placedModels
        stats.culled = culled
        stats.triangles = triangles - fringeTriangles
        stats.gpuMs = lastGPUMs
        return true
    }

    func waitIdle() {
        for _ in 0..<SceneRenderer.framesInFlight { inFlight.wait() }
        for _ in 0..<SceneRenderer.framesInFlight { inFlight.signal() }
    }
}
