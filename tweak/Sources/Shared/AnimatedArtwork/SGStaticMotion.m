// A still artwork can use the same real animated-artwork delivery path as a video.
// One cached, silent H.264 clip per image; no duplicate audio and no network.
#import "Core/SGCore.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import "SGStaticMotion.h"

static BOOL renderStill(NSURL *imageFile,NSURL *out) {
    UIImage *image=[UIImage imageWithContentsOfFile:imageFile.path];
    if (!image.CGImage || image.size.width<=0 || image.size.height<=0) return NO;
    const size_t width=720,height=960;
    CGSize size=CGSizeMake(width,height);
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat preferredFormat];format.scale=1;format.opaque=YES;
    UIImage *poster=[[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *c){
        [UIColor.blackColor setFill];UIRectFill((CGRect){CGPointZero,size});
        CGFloat scale=MAX(width/image.size.width,height/image.size.height);
        CGSize fill=CGSizeMake(image.size.width*scale,image.size.height*scale);
        [image drawInRect:CGRectMake((width-fill.width)/2,(height-fill.height)/2,fill.width,fill.height)];
    }];
    NSURL *partial=[out URLByAppendingPathExtension:@"partial"];
    [NSFileManager.defaultManager removeItemAtURL:partial error:nil];
    AVAssetWriter *writer=[AVAssetWriter assetWriterWithURL:partial fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey:AVVideoCodecTypeH264,AVVideoWidthKey:@(width),AVVideoHeightKey:@(height),
        AVVideoCompressionPropertiesKey:@{AVVideoAverageBitRateKey:@400000}}];
    AVAssetWriterInputPixelBufferAdaptor *adaptor=[AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey:@(width),(id)kCVPixelBufferHeightKey:@(height),
        (id)kCVPixelBufferCGImageCompatibilityKey:@YES,(id)kCVPixelBufferCGBitmapContextCompatibilityKey:@YES}];
    if(!writer || ![writer canAddInput:input])return NO;
    [writer addInput:input]; if(![writer startWriting])return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    CVPixelBufferRef pixel=NULL;
    if (!adaptor.pixelBufferPool || CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,adaptor.pixelBufferPool,&pixel)!=kCVReturnSuccess) {
        [writer cancelWriting];return NO;
    }
    CVPixelBufferLockBaseAddress(pixel,0);
    CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(CVPixelBufferGetBaseAddress(pixel),width,height,8,CVPixelBufferGetBytesPerRow(pixel),rgb,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(rgb);
    BOOL rendered=context!=NULL;
    if(context){CGContextDrawImage(context,CGRectMake(0,0,width,height),poster.CGImage);CGContextRelease(context);}
    CVPixelBufferUnlockBaseAddress(pixel,0);
    BOOL ok=rendered; CFTimeInterval deadline=CACurrentMediaTime()+15;
    for(int frame=0;ok&&frame<48;frame++){
        while(!input.readyForMoreMediaData && writer.status==AVAssetWriterStatusWriting && CACurrentMediaTime()<deadline) [NSThread sleepForTimeInterval:.005];
        ok=input.readyForMoreMediaData && writer.status==AVAssetWriterStatusWriting &&
            [adaptor appendPixelBuffer:pixel withPresentationTime:CMTimeMake(frame,16)];
    }
    CVPixelBufferRelease(pixel);
    if(!ok){[writer cancelWriting];[NSFileManager.defaultManager removeItemAtURL:partial error:nil];return NO;}
    [input markAsFinished];[writer endSessionAtSourceTime:CMTimeMake(48,16)];
    dispatch_semaphore_t finished=dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{dispatch_semaphore_signal(finished);}];
    if(dispatch_semaphore_wait(finished,dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC)) || writer.status!=AVAssetWriterStatusCompleted) return NO;
    return [NSFileManager.defaultManager moveItemAtURL:partial toURL:out error:nil];
}

void SGStaticMotionFile(NSURL *image,void(^done)(NSURL *file)) {
    static dispatch_queue_t queue; static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("syna.static-artwork",DISPATCH_QUEUE_SERIAL);});
    dispatch_async(queue,^{
        NSURL *dir=[[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"SYNA-static-motion-v1" isDirectory:YES];
        NSURL *out=[dir URLByAppendingPathComponent:[image.lastPathComponent stringByAppendingPathExtension:@"mp4"]];
        BOOL ok=[NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil] &&
            ([NSFileManager.defaultManager fileExistsAtPath:out.path] || renderStill(image,out));
        dispatch_async(dispatch_get_main_queue(),^{done(ok?out:nil);});
    });
}
