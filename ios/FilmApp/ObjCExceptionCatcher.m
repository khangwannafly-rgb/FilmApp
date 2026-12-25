#import "ObjCExceptionCatcher.h"

@implementation ObjCExceptionCatcher

+ (BOOL)executeBlock:(NS_NOESCAPE void (^)(void))block error:(NSError * _Nullable * _Nullable)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error != NULL) {
            NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
            NSString *name = exception.name ?: @"NSException";
            NSString *reason = exception.reason ?: @"Unknown reason";
            userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"%@: %@", name, reason];
            userInfo[@"ExceptionName"] = name;
            userInfo[@"ExceptionReason"] = reason;
            *error = [NSError errorWithDomain:@"com.filmapp.ObjCException" code:1 userInfo:userInfo];
        }
        return NO;
    }
}

@end
