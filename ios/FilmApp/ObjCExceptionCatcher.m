#import "ObjCExceptionCatcher.h"

@implementation ObjCExceptionCatcher

+ (BOOL)tryBlock:(void (NS_NOESCAPE ^)(void))block error:(NSError * _Nullable * _Nullable)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error != NULL) {
            NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
            userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"%@: %@",
                                                   exception.name ?: @"NSException",
                                                   exception.reason ?: @"Unknown Objective-C exception"];
            if (exception.callStackSymbols.count > 0) {
                userInfo[@"CallStack"] = [exception.callStackSymbols componentsJoinedByString:@"\n"];
            }
            *error = [NSError errorWithDomain:@"com.khang.filmapp.objc-exception"
                                         code:-1
                                     userInfo:userInfo];
        }
        return NO;
    }
}

@end
