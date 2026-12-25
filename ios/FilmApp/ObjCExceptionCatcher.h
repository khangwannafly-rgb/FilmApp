#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ObjCExceptionCatcher : NSObject
+ (BOOL)executeBlock:(NS_NOESCAPE void (^)(void))block error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(execute(_:));
@end

NS_ASSUME_NONNULL_END
