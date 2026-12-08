#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const kZTOInternalRequestPropertyKey;
FOUNDATION_EXPORT NSString * const kZTOFilterConfigDidChangeNotification;
FOUNDATION_EXPORT NSString * const kZTONotDispatchTriggeredNotification;

@interface ZTOFilterManager : NSObject

+ (instancetype)sharedManager;
+ (BOOL)isInternalRequest:(NSURLRequest *)request;

- (BOOL)shouldInterceptURL:(nullable NSURL *)url;
- (NSURLRequest *)prepareRequestForTracking:(NSURLRequest *)request
                               overrideBody:(nullable NSData *)overrideBody
                                outBodyData:(NSData * _Nullable * _Nullable)outBodyData;

- (NSData *)processResponseData:(NSData *)responseData
                       response:(nullable NSURLResponse *)response
                     requestURL:(nullable NSURL *)requestURL
                    requestBody:(nullable NSData *)requestBody;

#pragma mark - Configuration & Diagnostics
- (NSDictionary<NSString *, id> *)currentConfig;
- (void)saveConfig:(NSDictionary<NSString *, id> *)config;
- (NSArray<NSString *> *)defaultKeywords;
- (NSArray<NSString *> *)activeIncludeWords;
- (NSString *)lastSummaryText;
- (NSString *)recentLogTextWithMaxLines:(NSUInteger)maxLines;

@end

NS_ASSUME_NONNULL_END
