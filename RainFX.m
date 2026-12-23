#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static NSString *const kRainShaderSource = @"\n"
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"\n"
"struct RainUniforms {\n"
"    float time;\n"
"    float intensity;\n"
"    float speedFactor; // 0.0 = đứng yên/chậm (bong bóng chảy xuống), 1.0 = chạy nhanh (vệt mưa bắn tạt ngang)\n"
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
"// Layer 1: Bong bóng mưa đọng hai bên chảy từ từ xuống dưới (kiểu windshield)\n"
"float3 bubbleRainLayer(float2 uv, float t, float scale, float density) {\n"
"    float2 aspect = float2(1.8, 1.0);\n"
"    float2 st = uv * aspect * scale;\n"
"    float2 id = floor(st);\n"
"    float2 gv = fract(st) - 0.5;\n"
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
"            float cycle = fract(t * (0.065 + rnd2.x * 0.075) + rnd2.y);\n"
"            float slide = smoothstep(0.32, 1.0, cycle);\n"
"            \n"
"            float wobble = sin(uv.y * 28.0 + rnd * 12.0) * 0.06 * slide;\n"
"            float2 dropPos = offs + float2((rnd2.x - 0.5) * 0.55 + wobble, -0.35 + slide * 0.85);\n"
"            float2 d = gv - dropPos;\n"
"            \n"
"            float radius = mix(0.21, 0.14, slide) * (0.75 + 0.5 * rnd);\n"
"            float2 stretched = float2(d.x, d.y * mix(1.0, 0.72, slide));\n"
"            float dist = length(stretched);\n"
"            \n"
"            if (dist < radius) {\n"
"                float normDist = dist / radius;\n"
"                float lens = sqrt(max(0.0, 1.0 - normDist * normDist));\n"
"                float2 normal = (stretched / radius) * lens;\n"
"                float edge = smoothstep(1.0, 0.55, normDist);\n"
"                result.xy += normal * 0.048 * edge;\n"
"                result.z = max(result.z, edge);\n"
"            }\n"
"            \n"
"            if (slide > 0.05 && d.y < 0.0 && d.y > -slide * 0.85) {\n"
"                float trailWidth = radius * 0.42 * (1.0 - abs(d.y) / (slide * 0.85));\n"
"                if (abs(d.x) < trailWidth) {\n"
"                    float tMask = smoothstep(trailWidth, 0.0, abs(d.x)) * 0.55;\n"
"                    result.xy += float2(d.x * 0.04, 0.005) * tMask;\n"
"                    result.z = max(result.z, tMask * 0.65);\n"
"                }\n"
"            }\n"
"        }\n"
"    }\n"
"    return result;\n"
"}\n"
"\n"
"// Layer 2: Hạt mưa bắn văng tạt chéo ra hai mép khi chạy tốc độ cao (kiểu NFS & Racing-style)\n"
"float3 highSpeedStreakLayer(float2 uv, float t, float speedAmt) {\n"
"    if (speedAmt <= 0.01) return float3(0.0);\n"
"    \n"
"    // Vector hướng tâm tỏa ra 2 bên và hơi chếch lên/xuống như gió tạt vào kính xe\n"
"    float2 centered = uv - float2(0.5, 0.52);\n"
"    float distCenter = length(centered * float2(1.4, 1.0));\n"
"    if (distCenter < 0.16) return float3(0.0);\n"
"    \n"
"    float angle = atan2(centered.y, centered.x);\n"
"    float radial = log(max(distCenter, 0.05)) * 4.5 - t * (2.6 + speedAmt * 2.2);\n"
"    \n"
"    float2 grid = float2(angle * 16.0, radial * 2.2);\n"
"    float2 id = floor(grid);\n"
"    float2 gv = fract(grid) - 0.5;\n"
"    \n"
"    float rnd = hash12(id);\n"
"    if (rnd > 0.42 * speedAmt) return float3(0.0);\n"
"    \n"
"    float2 rnd2 = hash22(id);\n"
"    float2 pos = float2((rnd2.x - 0.5) * 0.5, (rnd2.y - 0.5) * 0.35);\n"
"    float2 d = gv - pos;\n"
"    \n"
"    // Kéo dãn giọt nước thành vệt xé gió theo hướng xuyên tâm\n"
"    float streakLen = mix(0.22, 0.46, speedAmt);\n"
"    float streakWidth = 0.11;\n"
"    float2 normD = float2(d.x / streakWidth, d.y / streakLen);\n"
"    float dist = length(normD);\n"
"    \n"
"    if (dist < 1.0) {\n"
"        float mask = smoothstep(1.0, 0.25, dist) * smoothstep(0.16, 0.42, distCenter);\n"
"        float head = smoothstep(-0.3, 0.8, normD.y); // Đầu giọt nước sáng rõ hơn đuôi vệt\n"
"        return float3(normalize(centered + 0.001) * 0.04 * mask, mask * (0.45 + 0.55 * head) * speedAmt);\n"
"    }\n"
"    return float3(0.0);\n"
"}\n"
"\n"
"fragment float4 rainFragment(VertexOut in [[stage_in]],\n"
"                             constant RainUniforms &u [[buffer(0)]]) {\n"
"    if (u.intensity <= 0.001) return float4(0.0);\n"
"    \n"
"    // Phủ 2/3 màn hình (1/3 trái + 1/3 phải), chừa đúng 1/3 ở giữa cho xe\n"
"    float edgeDist = abs(in.uv.x - 0.5) * 2.0;\n"
"    float sideMask = smoothstep(0.16, 0.52, edgeDist);\n"
"    if (sideMask <= 0.001) return float4(0.0);\n"
"    \n"
"    // Khi chạy nhanh, bong bóng tròn giảm bớt mật độ để nhường chỗ cho vệt mưa văng xé gió\n"
"    float bubbleDensity = sideMask * u.intensity * mix(1.0, 0.48, u.speedFactor);\n"
"    \n"
"    float3 layerLarge = bubbleRainLayer(in.uv, u.time, 9.2, bubbleDensity * 0.72);\n"
"    float3 layerSmall = bubbleRainLayer(in.uv + float2(0.37, 0.19), u.time * 0.8, 18.5, bubbleDensity * 0.88);\n"
"    float3 streaks = highSpeedStreakLayer(in.uv, u.time, u.speedFactor * u.intensity);\n"
"    \n"
"    float3 combined = layerLarge + layerSmall * 0.72 + streaks;\n"
"    float alpha = clamp(combined.z * u.intensity, 0.0, 0.96);\n"
"    if (alpha <= 0.01) return float4(0.0);\n"
"    \n"
"    float spec = clamp(length(combined.xy) * 24.0, 0.0, 1.0);\n"
"    float rim = smoothstep(0.20, 0.90, spec);\n"
"    float3 dropColor = mix(float3(0.48, 0.58, 0.68), float3(1.0, 1.0, 1.0), rim);\n"
"    \n"
"    return float4(dropColor, alpha * (0.48 + 0.50 * rim));\n"
"}\n";

typedef struct {
    float time;
    float intensity;
    float speedFactor;
    simd_float2 resolution;
} RainUniforms;

static BOOL gAutoRainActive = NO;
static float gEstimatedSpeed = 0.0f;
static CFTimeInterval gLastSampleTime = 0;
static NSInteger gRainStreak = 0;
static NSInteger gClearStreak = 0;
static uint8_t gPrevSideLuma[16] = {0};
static BOOL gHasPrevSideLuma = NO;

static IMP orig_nextDrawable = NULL;

static id<CAMetalDrawable> hooked_nextDrawable(id self, SEL _cmd) {
    id<CAMetalDrawable> drawable = ((id<CAMetalDrawable>(*)(id, SEL))orig_nextDrawable)(self, _cmd);
    if (!drawable) return nil;
    
    CFTimeInterval now = CACurrentMediaTime();
    CAMetalLayer *layer = (CAMetalLayer *)self;
    if (layer.bounds.size.width > 300 && (now - gLastSampleTime) >= 0.35) {
        gLastSampleTime = now;
        
        if (!layer.framebufferOnly) {
            id<MTLTexture> tex = drawable.texture;
            if (tex && tex.width > 120 && tex.height > 120) {
                // 1. Quét vùng bầu trời phía trên để nhận diện thời tiết QuantV RAIN & THUNDER
                NSUInteger skyW = 8;
                NSUInteger skyH = 4;
                NSUInteger skyX = tex.width / 3;
                NSUInteger skyY = tex.height / 7;
                
                uint8_t skyPixels[8 * 4 * 4];
                memset(skyPixels, 0, sizeof(skyPixels));
                [tex getBytes:skyPixels bytesPerRow:skyW * 4 fromRegion:MTLRegionMake2D(skyX, skyY, skyW, skyH) mipmapLevel:0];
                
                float totalSat = 0, totalLum = 0, stormRainCount = 0;
                int skyCount = (int)(skyW * skyH);
                for (int i = 0; i < skyCount; i++) {
                    float b = skyPixels[i * 4 + 0] / 255.0f;
                    float g = skyPixels[i * 4 + 1] / 255.0f;
                    float r = skyPixels[i * 4 + 2] / 255.0f;
                    
                    float maxC = fmaxf(r, fmaxf(g, b));
                    float minC = fminf(r, fminf(g, b));
                    float lum = 0.299f * r + 0.587f * g + 0.114f * b;
                    float sat = (maxC > 0.001f) ? ((maxC - minC) / maxC) : 0.0f;
                    
                    totalSat += sat;
                    totalLum += lum;
                    
                    BOOL isQuantVRain = (b >= r - 0.03f && sat < 0.34f && lum > 0.05f && lum < 0.72f);
                    BOOL isQuantVThunder = (b > g && g >= r && sat < 0.46f && lum > 0.04f && lum < 0.66f);
                    if (isQuantVRain || isQuantVThunder) {
                        stormRainCount += 1.0f;
                    }
                }
                
                float avgSat = totalSat / skyCount;
                float avgLum = totalLum / skyCount;
                float overcast = stormRainCount / skyCount;
                
                BOOL isRainSky = (overcast >= 0.58f && avgSat < 0.46f && avgLum > 0.04f && avgLum < 0.70f);
                if (isRainSky) {
                    gRainStreak++;
                    gClearStreak = 0;
                    if (gRainStreak >= 3) gAutoRainActive = YES;
                } else {
                    gClearStreak++;
                    gRainStreak = 0;
                    if (gClearStreak >= 3) gAutoRainActive = NO;
                }
                
                // 2. Quét biến thiên khung hình hai bên đường để nhận diện xe đang phóng tốc độ cao
                uint8_t sidePixels[4 * 4 * 4];
                memset(sidePixels, 0, sizeof(sidePixels));
                NSUInteger roadX = tex.width / 8;
                NSUInteger roadY = (tex.height * 3) / 5;
                [tex getBytes:sidePixels bytesPerRow:4 * 4 fromRegion:MTLRegionMake2D(roadX, roadY, 4, 4) mipmapLevel:0];
                
                float motionDiff = 0.0f;
                for (int i = 0; i < 16; i++) {
                    uint8_t luma = (uint8_t)(0.114f * sidePixels[i * 4 + 0] +
                                             0.587f * sidePixels[i * 4 + 1] +
                                             0.299f * sidePixels[i * 4 + 2]);
                    if (gHasPrevSideLuma) {
                        motionDiff += fabsf((float)luma - (float)gPrevSideLuma[i]) / 255.0f;
                    }
                    gPrevSideLuma[i] = luma;
                }
                gHasPrevSideLuma = YES;
                
                // Chuyển đổi độ biến thiên cảnh vật hai bên thành tốc độ xe (0.0 -> 1.0)
                float avgMotion = motionDiff / 16.0f;
                float targetSpeed = fminf(1.0f, fmaxf(0.0f, (avgMotion - 0.035f) / 0.14f));
                gEstimatedSpeed = gEstimatedSpeed * 0.65f + targetSpeed * 0.35f;
            }
        } else {
            layer.framebufferOnly = NO;
        }
    }
    return drawable;
}

@interface RainOverlayView : MTKView <MTKViewDelegate>
@property (nonatomic, strong) id<MTLCommandQueue> commandQueue;
@property (nonatomic, strong) id<MTLRenderPipelineState> pipelineState;
@property (nonatomic, assign) CFTimeInterval startTime;
@property (nonatomic, assign) CFTimeInterval lastFrameTime;
@property (nonatomic, assign) float currentIntensity;
@property (nonatomic, assign) float smoothSpeed;
@end

@implementation RainOverlayView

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
        self.currentIntensity = 0.0f;
        self.smoothSpeed = 0.0f;
        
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

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}

- (void)drawInMTKView:(MTKView *)view {
    CFTimeInterval now = CACurrentMediaTime();
    float dt = (float)(now - self.lastFrameTime);
    self.lastFrameTime = now;

    if (gAutoRainActive) {
        self.currentIntensity = MIN(1.0f, self.currentIntensity + dt * 0.55f);
    } else {
        self.currentIntensity = MAX(0.0f, self.currentIntensity - (dt / 4.5f));
    }

    if (self.currentIntensity <= 0.001f || !self.pipelineState) return;

    self.smoothSpeed += (gEstimatedSpeed - self.smoothSpeed) * MIN(1.0f, dt * 4.0f);

    MTLRenderPassDescriptor *rpd = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (!rpd || !drawable) return;

    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;

    id<MTLCommandBuffer> cmdBuf = [self.commandQueue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cmdBuf renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:self.pipelineState];

    RainUniforms uniforms;
    float flowBoost = gAutoRainActive ? (1.0f + self.smoothSpeed * 0.65f) : 1.75f;
    uniforms.time = (float)(now - self.startTime) * flowBoost;
    uniforms.intensity = self.currentIntensity;
    uniforms.speedFactor = self.smoothSpeed;
    uniforms.resolution = (simd_float2){(float)view.drawableSize.width, (float)view.drawableSize.height};

    [enc setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [enc endEncoding];

    [cmdBuf presentDrawable:drawable];
    [cmdBuf commit];
}

@end

static RainOverlayView *gRainView = nil;

static void attachRainOverlayToKeyWindow() {
    UIWindow *win = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) { win = w; break; }
            }
        }
    }
    if (!win) win = [UIApplication sharedApplication].windows.firstObject;
    if (!win) return;

    if (!gRainView) {
        gRainView = [[RainOverlayView alloc] initWithFrame:win.bounds];
        gRainView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }

    if (gRainView.superview != win) {
        gRainView.frame = win.bounds;
        [win addSubview:gRainView];
    }
    [win bringSubviewToFront:gRainView];
}

__attribute__((constructor))
static void initializeAutoMetalRainFX() {
    Method m = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
    if (m) {
        orig_nextDrawable = method_setImplementation(m, (IMP)hooked_nextDrawable);
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        attachRainOverlayToKeyWindow();
        [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer *timer) {
            attachRainOverlayToKeyWindow();
        }];
    });
}
