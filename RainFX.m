#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>

static NSString *const kRainShaderSource = @"\n"
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"\n"
"struct RainUniforms {\n"
"    float time;\n"
"    float intensity;\n"
"    float2 resolution;\n"
"};\n"
"\n"
"struct VertexOut {\n"
"    float4 position [[position]];\n"
"    float2 uv;\n"
"};\n"
"\n"
"vertex VertexOut rainVertex(uint vid [[vertex_id]]) {\n"
"    float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };\n"
"    float2 uv[4]  = { float2(0, 1),   float2(1, 1),  float2(0, 0),  float2(1, 0) };\n"
"    VertexOut out;\n"
"    out.position = float4(pos[vid], 0.0, 1.0);\n"
"    out.uv = uv[vid];\n"
"    return out;\n"
"}\n"
"\n"
"float hash12(float2 p) {\n"
"    float3 p3  = fract(float3(p.xyx) * 0.1031);\n"
"    p3 += dot(p3, p3.yzx + 33.33);\n"
"    return fract((p3.x + p3.y) * p3.z);\n"
"}\n"
"\n"
"float2 hash22(float2 p) {\n"
"    float3 p3 = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));\n"
"    p3 += dot(p3, p3.yzx + 33.33);\n"
"    return fract((p3.xx + p3.yz) * p3.zy);\n"
"}\n"
"\n"
"float3 rainLayer(float2 uv, float t, float scale, float density) {\n"
"    float2 aspect = float2(1.8, 1.0);\n"
"    float2 st = uv * aspect * scale;\n"
"    float2 id = floor(st);\n"
"    float2 gv = fract(st) - 0.5;\n"
"    \n"
"    float3 result = float3(0.0);\n"
"    \n"
"    for (int y = -1; y <= 1; y++) {\n"
"        for (int x = -1; x <= 1; x++) {\n"
"            float2 offs = float2(x, y);\n"
"            float2 cellId = id + offs;\n"
"            float rnd = hash12(cellId);\n"
"            if (rnd > density) continue;\n"
"            \n"
"            float2 rnd2 = hash22(cellId);\n"
"            float cycle = fract(t * (0.06 + rnd2.x * 0.07) + rnd2.y);\n"
"            float slide = smoothstep(0.35, 1.0, cycle);\n"
"            \n"
"            float wobble = sin(uv.y * 28.0 + rnd * 12.0) * 0.06 * slide;\n"
"            float2 dropPos = offs + float2((rnd2.x - 0.5) * 0.55 + wobble, -0.35 + slide * 0.85);\n"
"            float2 d = gv - dropPos;\n"
"            \n"
"            float radius = mix(0.16, 0.11, slide) * (0.7 + 0.5 * rnd);\n"
"            float2 stretched = float2(d.x, d.y * mix(1.0, 0.72, slide));\n"
"            float dist = length(stretched);\n"
"            \n"
"            if (dist < radius) {\n"
"                float normDist = dist / radius;\n"
"                float lens = sqrt(max(0.0, 1.0 - normDist * normDist));\n"
"                float2 normal = (stretched / radius) * lens;\n"
"                float edge = smoothstep(1.0, 0.65, normDist);\n"
"                result.xy += normal * 0.035 * edge;\n"
"                result.z = max(result.z, edge);\n"
"            }\n"
"            \n"
"            if (slide > 0.05 && d.y < 0.0 && d.y > -slide * 0.85) {\n"
"                float trailWidth = radius * 0.38 * (1.0 - abs(d.y) / (slide * 0.85));\n"
"                if (abs(d.x) < trailWidth) {\n"
"                    float tMask = smoothstep(trailWidth, 0.0, abs(d.x)) * 0.45;\n"
"                    result.xy += float2(d.x * 0.04, 0.005) * tMask;\n"
"                    result.z = max(result.z, tMask * 0.6);\n"
"                }\n"
"            }\n"
"        }\n"
"    }\n"
"    return result;\n"
"}\n"
"\n"
"fragment float4 rainFragment(VertexOut in [[stage_in]],\n"
"                             constant RainUniforms &u [[buffer(0)]]) {\n"
"    if (u.intensity <= 0.001) return float4(0.0);\n"
"    \n"
"    float edgeDist = abs(in.uv.x - 0.5) * 2.0;\n"
"    float sideMask = smoothstep(0.28, 0.82, edgeDist);\n"
"    if (sideMask <= 0.001) return float4(0.0);\n"
"    \n"
"    float activeDensity = sideMask * u.intensity;\n"
"    \n"
"    float3 layerLarge = rainLayer(in.uv, u.time, 11.0, activeDensity * 0.55);\n"
"    float3 layerSmall = rainLayer(in.uv + float2(0.37, 0.19), u.time * 0.75, 22.0, activeDensity * 0.75);\n"
"    \n"
"    float3 combined = layerLarge + layerSmall * 0.65;\n"
"    float alpha = clamp(combined.z * u.intensity, 0.0, 0.85);\n"
"    if (alpha <= 0.01) return float4(0.0);\n"
"    \n"
"    float spec = clamp(length(combined.xy) * 26.0, 0.0, 1.0);\n"
"    float rim = smoothstep(0.25, 0.95, spec);\n"
"    float3 dropColor = mix(float3(0.72, 0.80, 0.88), float3(1.0, 0.98, 0.95), rim);\n"
"    \n"
"    return float4(dropColor, alpha * (0.28 + 0.55 * rim));\n"
"}\n";

typedef struct {
    float time;
    float intensity;
    simd_float2 resolution;
} RainUniforms;

@interface AutoRainOverlayView : MTKView <MTKViewDelegate>
@property (nonatomic, strong) id<MTLCommandQueue> commandQueue;
@property (nonatomic, strong) id<MTLRenderPipelineState> pipelineState;
@property (nonatomic, assign) CFTimeInterval startTime;
@property (nonatomic, assign) CFTimeInterval lastFrameTime;
@property (nonatomic, assign) CFTimeInterval lastCheckTime;
@property (nonatomic, assign) BOOL detectedRain;
@property (nonatomic, assign) float currentIntensity;
@property (nonatomic, assign) NSInteger rainConfirmStreak;
@property (nonatomic, assign) NSInteger clearConfirmStreak;
@end

@implementation AutoRainOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    self = [super initWithFrame:frame device:dev];
    if (self && dev) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.framebufferOnly = YES;
        self.preferredFramesPerSecond = 60;
        self.delegate = self;
        self.startTime = CACurrentMediaTime();
        self.lastFrameTime = self.startTime;
        self.lastCheckTime = self.startTime;
        self.detectedRain = NO;
        self.currentIntensity = 0.0f;
        self.rainConfirmStreak = 0;
        self.clearConfirmStreak = 0;
        
        self.commandQueue = [dev newCommandQueue];
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kRainShaderSource options:nil error:&err];
        if (lib) {
            MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
            desc.vertexFunction = [lib newFunctionWithName:@"rainVertex"];
            desc.fragmentFunction = [lib newFunctionWithName:@"rainFragment"];
            desc.colorAttachments[0].pixelFormat = self.colorPixelFormat;
            desc.colorAttachments[0].blendingEnabled = YES;
            desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
            desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
            desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
            desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            self.pipelineState = [dev newRenderPipelineStateWithDescriptor:desc error:&err];
        }
    }
    return self;
}

- (void)analyzeScreenWeather {
    UIWindow *win = self.window;
    if (!win) return;
    
    CGSize winSize = win.bounds.size;
    CGRect sampleRect = CGRectMake(winSize.width * 0.25, winSize.height * 0.12,
                                   winSize.width * 0.50, winSize.height * 0.20);
    
    const int w = 6;
    const int h = 6;
    uint8_t rawData[w * h * 4];
    memset(rawData, 0, sizeof(rawData));
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rawData, w, h, 8, w * 4, colorSpace,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if (!ctx) return;
    
    BOOL prevHidden = self.hidden;
    self.hidden = YES;
    
    CGContextScaleCTM(ctx, (CGFloat)w / sampleRect.size.width, (CGFloat)h / sampleRect.size.height);
    CGContextTranslateCTM(ctx, -sampleRect.origin.x, -sampleRect.origin.y);
    [win.layer renderInContext:ctx];
    
    self.hidden = prevHidden;
    CGContextRelease(ctx);
    
    float totalSat = 0.0f;
    float totalLum = 0.0f;
    float coolToneCount = 0.0f;
    const int pixelCount = w * h;
    
    for (int i = 0; i < pixelCount; i++) {
        float r = rawData[i * 4 + 0] / 255.0f;
        float g = rawData[i * 4 + 1] / 255.0f;
        float b = rawData[i * 4 + 2] / 255.0f;
        
        float maxC = fmaxf(r, fmaxf(g, b));
        float minC = fminf(r, fminf(g, b));
        float lum = 0.299f * r + 0.587f * g + 0.114f * b;
        float sat = (maxC > 0.001f) ? ((maxC - minC) / maxC) : 0.0f;
        
        totalSat += sat;
        totalLum += lum;
        if (b >= r - 0.04f && sat < 0.34f && lum > 0.08f && lum < 0.72f) {
            coolToneCount += 1.0f;
        }
    }
    
    float avgSat = totalSat / pixelCount;
    float avgLum = totalLum / pixelCount;
    float overcastRatio = coolToneCount / pixelCount;
    
    BOOL looksLikeRain = (overcastRatio >= 0.62f && avgSat < 0.32f && avgLum > 0.07f && avgLum < 0.70f);
    
    if (looksLikeRain) {
        self.rainConfirmStreak++;
        self.clearConfirmStreak = 0;
        if (self.rainConfirmStreak >= 2) {
            self.detectedRain = YES;
        }
    } else {
        self.clearConfirmStreak++;
        self.rainConfirmStreak = 0;
        if (self.clearConfirmStreak >= 2) {
            self.detectedRain = NO;
        }
    }
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}

- (void)drawInMTKView:(MTKView *)view {
    CFTimeInterval now = CACurrentMediaTime();
    float dt = (float)(now - self.lastFrameTime);
    self.lastFrameTime = now;
    
    if (now - self.lastCheckTime >= 0.8) {
        self.lastCheckTime = now;
        [self analyzeScreenWeather];
    }
    
    if (self.detectedRain) {
        self.currentIntensity = MIN(1.0f, self.currentIntensity + dt * 0.5f);
    } else {
        self.currentIntensity = MAX(0.0f, self.currentIntensity - (dt / 4.5f));
    }
    
    if (self.currentIntensity <= 0.001f || !self.pipelineState) return;
    
    MTLRenderPassDescriptor *rpd = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!rpd || !drawable) return;
    
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    
    id<MTLCommandBuffer> cmdBuf = [self.commandQueue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:self.pipelineState];
    
    RainUniforms uniforms;
    float flowBoost = self.detectedRain ? 1.0f : 1.75f;
    uniforms.time = (float)(now - self.startTime) * flowBoost;
    uniforms.intensity = self.currentIntensity;
    uniforms.resolution = (simd_float2){(float)view.drawableSize.width, (float)view.drawableSize.height};
    
    [enc setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [enc endEncoding];
    
    [cmdBuf presentDrawable:drawable];
    [cmdBuf commit];
}

@end

static AutoRainOverlayView *gAutoRainView = nil;

static void setupAutoRainOverlay() {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *win = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.isKeyWindow) { win = w; break; }
                }
            }
        }
        if (!win) win = [UIApplication sharedApplication].windows.firstObject;
        if (!win || gAutoRainView) return;

        gAutoRainView = [[AutoRainOverlayView alloc] initWithFrame:win.bounds];
        gAutoRainView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [win addSubview:gAutoRainView];
    });
}

__attribute__((constructor))
static void initializeAutoRainFX() {
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        setupAutoRainOverlay();
    }];
}
