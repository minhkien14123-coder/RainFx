#import "RendererBridge.h"

@implementation NewGenBridge
- (instancetype)initWithDevice:(id<MTLDevice>)device
                       library:(id<MTLLibrary>)library
                    pixelFormat:(MTLPixelFormat)pixelFormat {
    self = [super init];
    if (!self) return nil;

    id<MTLFunction> vertex = [library newFunctionWithName:@"NewGenFullscreenVertex"];
    id<MTLFunction> fragment = [library newFunctionWithName:@"NewGenENBPost"];
    if (!vertex || !fragment) {
        NSLog(@"NewGen: missing Metal vertex or fragment function");
        return nil;
    }

    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = vertex;
    descriptor.fragmentFunction = fragment;
    descriptor.colorAttachments[0].pixelFormat = pixelFormat;

    NSError *error = nil;
    _pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!_pipeline) {
        NSLog(@"NewGen pipeline creation failed: %@", error);
        return nil;
    }
    return self;
}
@end
