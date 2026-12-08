#import "ZTOFilterManager.h"
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <math.h>
#import <unistd.h>

NSString * const kZTOInternalRequestPropertyKey = @"ZTOAddressFilterInternalRequest";
NSString * const kZTOFilterConfigDidChangeNotification = @"ZTOFilterConfigDidChangeNotification";
NSString * const kZTONotDispatchTriggeredNotification = @"ZTONotDispatchTriggeredNotification";

// ====== 默认推送与通知配置 ======
static NSString * const kDefaultBarkKey = @"BApQ6cMJmhpRwiWGQJmJJj";
static NSString * const kBarkGroup = @"快递相关";
static NSInteger const kBarkTTL = 600;
static NSString * const kBarkIcon = @"https://gitlab.com/lodepuly/iconlibrary/-/raw/master/Other_icon/120px/ZTO.png";

@interface ZTOFilterManager ()
@property (nonatomic, strong) dispatch_queue_t logQueue;
@property (nonatomic, strong) NSURLSession *internalSession;
@property (nonatomic, strong) NSRegularExpression *targetURLPattern;
@property (nonatomic, strong) NSRegularExpression *flagRegex1;
@property (nonatomic, strong) NSRegularExpression *flagRegex0;
@property (nonatomic, strong) NSNumberFormatter *weightFormatter;
@property (nonatomic, strong) NSRegularExpression *mobileRegex;
@property (nonatomic, copy) NSArray<NSString *> *defaultIncludeWords;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *configDict;
@property (nonatomic, copy) NSString *latestSummary;
@property (nonatomic, assign) NSUInteger lastFilteredLength;
@property (nonatomic, assign) NSUInteger lastFilteredHash;
@property (nonatomic, assign) NSTimeInterval lastFilteredTime;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *recentSniffSignatures;
@end

@implementation ZTOFilterManager

+ (instancetype)sharedManager {
    static ZTOFilterManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _logQueue = dispatch_queue_create("com.tlsf.ztoaddressfilter.log", DISPATCH_QUEUE_SERIAL);

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 10.0;
        cfg.timeoutIntervalForResource = 15.0;
        _internalSession = [NSURLSession sessionWithConfiguration:cfg];

        _targetURLPattern = [NSRegularExpression regularExpressionWithPattern:@"^https?://zztgateway\\.zt-express\\.com/NOT_DISPATCH_DETAIL_BUILD_LIST"
                                                                        options:NSRegularExpressionCaseInsensitive
                                                                          error:nil];
        _flagRegex1 = [NSRegularExpression regularExpressionWithPattern:@"\"arriveNotDispatchFlag\"\\s*:\\s*1\\b"
                                                                  options:0
                                                                    error:nil];
        _flagRegex0 = [NSRegularExpression regularExpressionWithPattern:@"\"arriveNotDispatchFlag\"\\s*:\\s*0\\b"
                                                                  options:0
                                                                    error:nil];

        _weightFormatter = [[NSNumberFormatter alloc] init];
        _weightFormatter.numberStyle = NSNumberFormatterDecimalStyle;
        _weightFormatter.usesGroupingSeparator = NO;
        _weightFormatter.minimumFractionDigits = 0;
        _weightFormatter.maximumFractionDigits = 4;

        _mobileRegex = [NSRegularExpression regularExpressionWithPattern:@"1[3-9]\\d{9}"
                                                                  options:0
                                                                    error:nil];
        _recentSniffSignatures = [NSMutableDictionary dictionary];
        _latestSummary = @"尚未触发有到未派列表刷新";

        _defaultIncludeWords = @[
            @"郎",
            @"东航",
            @"天伦",
            @"金牛",
            @"安居小区",
            @"鑫港",
            @"华川保温",
            @"米朗",
            @"牛头王",
            @"金鑫",
            @"恒泰",
            @"霍庄村4组",
            @"霍庄加油站",
            @"霍庄社区4组",
            @"霍庄八组",
            @"霍庄社区四组",
            @"西环一路金",
            @"霍庄社区八组",
            @"千泓",
            @"建设西路117",
            @"香芝源",
            @"中天摩擦",
            @"和谐路28号",
            @"霍庄四组",
            @"傲晨",
            @"筑尔梦",
            @"山食品",
            @"通广实业",
            @"彩印",
            @"雷山",
            @"110",
            @"首府",
            @"福运超市",
            @"中天利车片厂",
            @"农商智慧城",
            @"汉光酒业",
            @"鹏鹏",
            @"枣福",
            @"科目三",
            @"霍庄四队",
            @"胜意",
            @"霍庄安居",
            @"泓源建材",
            @"霍庄村四组",
            @"互众添鑫箱包",
            @"牛山小区",
            @"诚信石材",
            @"东北120米",
            @"怡丰牛头",
            @"太古泉路与西环一路交叉口",
            @"发展大道22号",
            @"霍庄4组",
            @"建设西路117号",
            @"建设西路106号",
            @"24号",
            @"汉光酒厂",
            @"社区四组",
            @"恒泰电子厂",
            @"大道21"
        ];

        [self loadConfigFromDisk];
    }
    return self;
}

+ (BOOL)isInternalRequest:(NSURLRequest *)request {
    if (!request) return NO;
    return [NSURLProtocol propertyForKey:kZTOInternalRequestPropertyKey inRequest:request] != nil;
}

#pragma mark - Paths & Configuration Persistence

- (NSString *)documentsDirectory {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return paths.firstObject ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
}

- (NSString *)logFilePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"ZTOAddressFilter.log"];
}

- (NSString *)configFilePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"zto_address_filter_config.json"];
}

- (NSString *)customKeywordsFilePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"zto_filter_keywords.txt"];
}

- (NSString *)sniffFlagFilePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"zto_sniff_gateway.flag"];
}

- (NSString *)sniffLogFilePath {
    return [[self documentsDirectory] stringByAppendingPathComponent:@"zto_gateway_sniff.jsonl"];
}

- (BOOL)isSnifferEnabled {
    const char *path = [self sniffFlagFilePath].UTF8String;
    return path != NULL && access(path, F_OK) == 0;
}

- (NSMutableDictionary<NSString *, id> *)defaultConfigDictionary {
    return [@{
        @"enabled": @YES,
        @"pinUnmatchedToTop": @YES, // 默认将不在关键词列表里的包裹置顶在最上方（不过滤）
        @"sortByPriority": @YES,
        @"highlightInList": @YES,
        @"heavyWeightThreshold": @(3.0),
        @"enableBark": @YES,
        @"barkKey": kDefaultBarkKey,
        @"enableLocalNotify": @NO,
        @"enableInAppToast": @YES,
        @"keywords": self.defaultIncludeWords
    } mutableCopy];
}

- (NSArray<NSString *> *)loadLegacyKeywordsFileIfPresent {
    NSString *customPath = [self customKeywordsFilePath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:customPath]) return nil;
    NSString *content = [NSString stringWithContentsOfFile:customPath encoding:NSUTF8StringEncoding error:nil];
    if (!content.length) return nil;
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSString *raw in lines) {
        NSString *w = [raw stringByTrimmingCharactersInSet:ws];
        if (w.length > 0 && ![w hasPrefix:@"#"] && ![seen containsObject:w]) {
            [seen addObject:w];
            [words addObject:w];
        }
    }
    return words.count > 0 ? words : nil;
}

- (void)loadConfigFromDisk {
    NSMutableDictionary *merged = [self defaultConfigDictionary];
    NSData *data = [NSData dataWithContentsOfFile:[self configFilePath]];
    if (data.length > 0) {
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            [merged addEntriesFromDictionary:(NSDictionary *)obj];
        }
    } else {
        NSArray<NSString *> *legacy = [self loadLegacyKeywordsFileIfPresent];
        if (legacy.count > 0) {
            merged[@"keywords"] = legacy;
        }
    }
    @synchronized(self) {
        self.configDict = merged;
    }
}

- (NSDictionary<NSString *, id> *)currentConfig {
    @synchronized(self) {
        return [self.configDict copy];
    }
}

- (void)saveConfig:(NSDictionary<NSString *, id> *)config {
    if (![config isKindOfClass:[NSDictionary class]]) return;
    NSMutableDictionary *merged = [self defaultConfigDictionary];
    [merged addEntriesFromDictionary:config];

    @synchronized(self) {
        self.configDict = merged;
    }

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:merged options:NSJSONWritingPrettyPrinted error:nil];
    if (jsonData) {
        [jsonData writeToFile:[self configFilePath] atomically:YES];
    }
    [self writeLog:@"⚙️ 配置已更新 (关键词:%lu个, 非关键词置顶:%@, 排序:%@, 高亮:%@)",
                   (unsigned long)[self activeIncludeWords].count,
                   [merged[@"pinUnmatchedToTop"] boolValue] ? @"开" : @"关",
                   [merged[@"sortByPriority"] boolValue] ? @"开" : @"关",
                   [merged[@"highlightInList"] boolValue] ? @"开" : @"关"];

    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kZTOFilterConfigDidChangeNotification object:nil];
    });
}

- (NSArray<NSString *> *)defaultKeywords {
    return self.defaultIncludeWords;
}

- (NSArray<NSString *> *)activeIncludeWords {
    @synchronized(self) {
        id kws = self.configDict[@"keywords"];
        if ([kws isKindOfClass:[NSArray class]]) {
            NSMutableArray<NSString *> *clean = [NSMutableArray array];
            for (id item in (NSArray *)kws) {
                if ([item isKindOfClass:[NSString class]]) {
                    NSString *w = [(NSString *)item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (w.length > 0 && ![w hasPrefix:@"#"]) {
                        [clean addObject:w];
                    }
                }
            }
            return clean;
        }
    }
    return self.defaultIncludeWords;
}

- (NSString *)lastSummaryText {
    @synchronized(self) {
        return self.latestSummary ?: @"尚未触发刷新";
    }
}

- (NSString *)recentLogTextWithMaxLines:(NSUInteger)maxLines {
    NSString *content = [NSString stringWithContentsOfFile:[self logFilePath] encoding:NSUTF8StringEncoding error:nil];
    if (!content.length) return @"";
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *l in lines) {
        if (l.length > 0) [nonEmpty addObject:l];
    }
    if (nonEmpty.count <= maxLines) {
        return [nonEmpty componentsJoinedByString:@"\n"];
    }
    NSArray<NSString *> *tail = [nonEmpty subarrayWithRange:NSMakeRange(nonEmpty.count - maxLines, maxLines)];
    return [tail componentsJoinedByString:@"\n"];
}

#pragma mark - Logging

- (void)writeLog:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[ZTOAddressFilter] %@", msg);

    dispatch_async(self.logQueue, ^{
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [fmt stringFromDate:[NSDate date]], msg];
        NSString *path = [self logFilePath];

        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs fileSize] > 1024 * 1024) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (fh) {
            [fh seekToEndOfFile];
            NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
            if (data) [fh writeData:data];
            [fh closeFile];
        }
    });
}

#pragma mark - URL & Request Body Helpers

- (BOOL)isNotDispatchURL:(NSURL *)url {
    NSString *urlStr = url.absoluteString;
    if (!urlStr.length) return NO;
    NSRange full = NSMakeRange(0, urlStr.length);
    return [self.targetURLPattern firstMatchInString:urlStr options:0 range:full] != nil;
}

- (BOOL)shouldSniffURL:(NSURL *)url {
    if (![self isSnifferEnabled]) return NO;
    NSString *host = url.host.lowercaseString;
    if (!host.length) return NO;
    if ([host isEqualToString:@"fscdn.zto.com"] ||
        [host isEqualToString:@"zzt-static.zto.com"] ||
        [host isEqualToString:@"zrn.zto.com"]) {
        return NO;
    }
    BOOL hostMatched = [host isEqualToString:@"zztgateway.zt-express.com"] ||
                       [host hasSuffix:@".zt-express.com"] ||
                       [host hasSuffix:@".zto.com"];
    if (!hostMatched) return NO;

    NSString *ext = url.pathExtension.lowercaseString;
    if (ext.length > 0) {
        static NSSet<NSString *> *staticExts = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            staticExts = [NSSet setWithObjects:@"png", @"jpg", @"jpeg", @"webp", @"gif", @"svg",
                          @"mp3", @"wav", @"zip", @"gz", @"js", @"css", @"html", @"htm",
                          @"ttf", @"woff", @"ico", nil];
        });
        if ([staticExts containsObject:ext]) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)shouldInterceptURL:(NSURL *)url {
    return [self isNotDispatchURL:url] || [self shouldSniffURL:url];
}

- (NSData *)readDataFromStream:(NSInputStream *)stream {
    if (!stream) return nil;
    NSMutableData *data = [NSMutableData data];
    [stream open];
    uint8_t buf[4096];
    while ([stream hasBytesAvailable]) {
        NSInteger read = [stream read:buf maxLength:sizeof(buf)];
        if (read > 0) {
            [data appendBytes:buf length:read];
        } else {
            break;
        }
    }
    [stream close];
    return data.length ? data : nil;
}

- (NSURLRequest *)prepareRequestForTracking:(NSURLRequest *)request
                               overrideBody:(NSData *)overrideBody
                                outBodyData:(NSData **)outBodyData {
    if (!request) {
        if (outBodyData) *outBodyData = nil;
        return request;
    }

    NSURLRequest *returnReq = request;
    NSData *bodyData = overrideBody ?: request.HTTPBody;
    if (!bodyData && request.HTTPBodyStream) {
        bodyData = [self readDataFromStream:request.HTTPBodyStream];
        if (bodyData) {
            NSMutableURLRequest *mutableReq = [request mutableCopy];
            mutableReq.HTTPBody = bodyData;
            returnReq = mutableReq;
        }
    }

    if (outBodyData) {
        *outBodyData = bodyData;
    }
    return returnReq;
}

#pragma mark - Parcel Classification (Weight / Timeliness / Value-Added / Area)

- (double)billWeightForItem:(NSDictionary *)item {
    if (![item isKindOfClass:[NSDictionary class]]) return 0.0;
    NSArray<NSString *> *keys = @[@"routeAllMaxWeight", @"weight", @"realWeight", @"billingWeight", @"pkgWeight"];
    id rawVal = nil;
    for (NSString *k in keys) {
        id v = item[k];
        if (v && v != [NSNull null]) {
            rawVal = v;
            break;
        }
    }
    if (!rawVal) return 0.0;

    double w = 0.0;
    if ([rawVal isKindOfClass:[NSNumber class]]) {
        w = [rawVal doubleValue];
    } else if ([rawVal isKindOfClass:[NSString class]]) {
        w = [rawVal doubleValue];
    }
    if (isnan(w) || isinf(w)) return 0.0;
    return w;
}

- (NSString *)formatWeightForItem:(NSDictionary *)item {
    double w = [self billWeightForItem:item];
    if (w <= 0.0) return @"0kg";
    NSString *numStr = [self.weightFormatter stringFromNumber:@(w)] ?: [NSString stringWithFormat:@"%g", w];
    return [NSString stringWithFormat:@"%@kg", numStr];
}

- (NSString *)stringValueForBill:(NSDictionary *)item key:(NSString *)key fallback:(NSString *)fallback {
    if (![item isKindOfClass:[NSDictionary class]]) return fallback;
    id val = item[key];
    if (!val || val == [NSNull null]) return fallback;
    NSString *str = [val isKindOfClass:[NSString class]] ? val : [val description];
    return str.length > 0 ? str : fallback;
}

- (NSString *)combinedTagTextForItem:(NSDictionary *)item keys:(NSArray<NSString *> *)keys {
    if (![item isKindOfClass:[NSDictionary class]]) return @"";
    NSMutableString *buf = [NSMutableString string];
    for (NSString *k in keys) {
        id val = item[k];
        if (!val || val == [NSNull null]) continue;
        if ([val isKindOfClass:[NSString class]]) {
            [buf appendFormat:@" %@", val];
        } else if ([val isKindOfClass:[NSArray class]]) {
            for (id elem in (NSArray *)val) {
                if ([elem isKindOfClass:[NSString class]]) {
                    [buf appendFormat:@" %@", elem];
                } else if ([elem isKindOfClass:[NSDictionary class]]) {
                    for (id subVal in [(NSDictionary *)elem allValues]) {
                        if ([subVal isKindOfClass:[NSString class]]) {
                            [buf appendFormat:@" %@", subVal];
                        }
                    }
                }
            }
        }
    }
    return buf;
}

- (BOOL)hasTruthyFlagInItem:(NSDictionary *)item keys:(NSArray<NSString *> *)keys {
    for (NSString *k in keys) {
        id v = item[k];
        if (!v || v == [NSNull null]) continue;
        if ([v isKindOfClass:[NSNumber class]] && [v doubleValue] > 0) return YES;
        if ([v isKindOfClass:[NSString class]]) {
            NSString *lower = [(NSString *)v lowercaseString];
            if ([lower isEqualToString:@"true"] || [lower isEqualToString:@"1"] || [lower isEqualToString:@"y"] || [lower isEqualToString:@"yes"]) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isTimelinessBill:(NSDictionary *)item {
    if (![item isKindOfClass:[NSDictionary class]]) return NO;

    static NSArray<NSString *> *flagKeys = nil;
    static NSArray<NSString *> *textKeys = nil;
    static NSArray<NSString *> *timelyWords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        flagKeys = @[@"isTimeliness", @"timelinessFlag", @"isOvertime", @"overTimeFlag",
                     @"urgentFlag", @"promiseFlag", @"isPromise", @"starFlag",
                     @"vipFlag", @"isVip", @"hurryFlag"];
        textKeys = @[@"productList", @"tagList", @"labelList", @"billLabels", @"serviceList",
                     @"productName", @"serviceName", @"productTypeName", @"timelinessDesc", @"remark"];
        timelyWords = @[@"标快", @"好快", @"尊享", @"星联", @"当日达", @"次日达", @"半日达",
                        @"隔日达", @"限时", @"时效", @"加急", @"催", @"超时", @"承诺",
                        @"两小时", @"2小时", @"1小时", @"航空", @"生鲜", @"特快", @"预约", @"极速"];
    });

    if ([self hasTruthyFlagInItem:item keys:flagKeys]) return YES;

    NSString *blob = [self combinedTagTextForItem:item keys:textKeys];
    if (blob.length > 0) {
        for (NSString *kw in timelyWords) {
            if ([blob rangeOfString:kw options:NSLiteralSearch].location != NSNotFound) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isValueAddedBill:(NSDictionary *)item {
    if (![item isKindOfClass:[NSDictionary class]]) return NO;

    static NSArray<NSString *> *numKeys = nil;
    static NSArray<NSString *> *arrKeys = nil;
    static NSArray<NSString *> *flagKeys = nil;
    static NSArray<NSString *> *textKeys = nil;
    static NSArray<NSString *> *vasWords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        numKeys = @[@"codAmount", @"arrivalFee", @"collectSum", @"valuationFee", @"insureFee"];
        arrKeys = @[@"vasList", @"valueAddedList", @"valueAddedDTOList"];
        flagKeys = @[@"signBillReturn", @"needCall", @"doorDelivery", @"isCod", @"isArrivalPay"];
        textKeys = @[@"productList", @"vasList", @"valueAddedList", @"valueAddedDTOList",
                     @"vasNames", @"serviceList", @"productName", @"serviceName",
                     @"tagList", @"labelList", @"vasDesc", @"remark"];
        vasWords = @[@"到付", @"代收", @"保价", @"签单", @"返还", @"送货上门", @"上门",
                     @"电联", @"按需", @"隐私", @"验视", @"开箱", @"口令", @"验证码",
                     @"密码签收", @"冷链", @"贵重", @"易碎", @"退改", @"拦截", @"改址"];
    });

    for (NSString *k in numKeys) {
        id v = item[k];
        if ([v respondsToSelector:@selector(doubleValue)] && [v doubleValue] > 0.0) return YES;
    }
    for (NSString *k in arrKeys) {
        id v = item[k];
        if ([v isKindOfClass:[NSArray class]] && [(NSArray *)v count] > 0) return YES;
    }
    if ([self hasTruthyFlagInItem:item keys:flagKeys]) return YES;

    NSString *blob = [self combinedTagTextForItem:item keys:textKeys];
    if (blob.length > 0) {
        for (NSString *kw in vasWords) {
            if ([blob rangeOfString:kw options:NSLiteralSearch].location != NSNotFound) {
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)isAreaMatchedBill:(NSDictionary *)item withKeywords:(NSArray<NSString *> *)keywords {
    if (![item isKindOfClass:[NSDictionary class]] || keywords.count == 0) return NO;
    NSString *addr = [self stringValueForBill:item key:@"receiveAddress" fallback:@""];
    if (!addr.length) return NO;
    for (NSString *kw in keywords) {
        if ([addr rangeOfString:kw options:NSLiteralSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

- (void)applyHighlightToBill:(NSMutableDictionary *)item
                 isUnmatched:(BOOL)isUnmatched
                    isTimely:(BOOL)isTimely
                       isVas:(BOOL)isVas
                     isHeavy:(BOOL)isHeavy {
    if (![item isKindOfClass:[NSMutableDictionary class]]) return;
    // 时效件/增值件保持掌中通原始显示，仅高亮非关键词包裹与重件
    if (!isUnmatched && !isHeavy) return;

    // 1. 前置 productList 高亮标签胶囊
    NSMutableArray *prodList = nil;
    id rawProd = item[@"productList"];
    if ([rawProd isKindOfClass:[NSMutableArray class]]) {
        prodList = rawProd;
    } else if ([rawProd isKindOfClass:[NSArray class]]) {
        prodList = [rawProd mutableCopy];
    } else {
        prodList = [NSMutableArray array];
    }

    NSMutableArray<NSString *> *badges = [NSMutableArray array];
    if (isUnmatched) [badges addObject:@"⚠️非片区"];
    if (isHeavy) [badges addObject:[NSString stringWithFormat:@"⚖️重件%@", [self formatWeightForItem:item]]];

    for (NSInteger i = (NSInteger)badges.count - 1; i >= 0; i--) {
        NSString *b = badges[i];
        if (![prodList containsObject:b]) {
            [prodList insertObject:b atIndex:0];
        }
    }
    item[@"productList"] = prodList;

    // 2. 前置 receiveAddress 简洁高亮角标（仅未添加过时添加）
    NSString *origAddr = [self stringValueForBill:item key:@"receiveAddress" fallback:@""];
    if (origAddr.length > 0 && ![origAddr hasPrefix:@"【"]) {
        NSMutableArray<NSString *> *shortTags = [NSMutableArray array];
        if (isUnmatched) [shortTags addObject:@"⚠️非片区"];
        if (isHeavy) [shortTags addObject:[NSString stringWithFormat:@"⚖️%@", [self formatWeightForItem:item]]];

        if (shortTags.count > 0) {
            item[@"receiveAddress"] = [NSString stringWithFormat:@"【%@】%@",
                                       [shortTags componentsJoinedByString:@" "],
                                       origAddr];
        }
    }
}

- (NSString *)extractFlagTextFromRequestBody:(NSData *)requestBody {
    if (!requestBody.length) return @"未知模式";
    NSString *raw = [[NSString alloc] initWithData:requestBody encoding:NSUTF8StringEncoding];
    if (!raw.length) return @"未知模式";

    NSString *decoded = [raw stringByRemovingPercentEncoding] ?: raw;
    NSRange fullDecoded = NSMakeRange(0, decoded.length);

    if ([self.flagRegex1 firstMatchInString:decoded options:0 range:fullDecoded] ||
        [decoded containsString:@"arriveNotDispatchFlag=1"] ||
        [raw containsString:@"arriveNotDispatchFlag%22%20%3A%201"] ||
        [raw containsString:@"arriveNotDispatchFlag%22%3A1"]) {
        return @"有到未派";
    }

    if ([self.flagRegex0 firstMatchInString:decoded options:0 range:fullDecoded] ||
        [decoded containsString:@"arriveNotDispatchFlag=0"] ||
        [raw containsString:@"arriveNotDispatchFlag%22%20%3A%200"] ||
        [raw containsString:@"arriveNotDispatchFlag%22%3A0"]) {
        return @"全部发件";
    }

    return @"未知模式";
}

- (BOOL)isTruthyStatus:(id)statusVal {
    if (!statusVal || statusVal == [NSNull null]) return NO;
    if ([statusVal isKindOfClass:[NSNumber class]]) {
        return [statusVal boolValue];
    }
    if ([statusVal isKindOfClass:[NSString class]]) {
        NSString *lower = [(NSString *)statusVal lowercaseString];
        return lower.length > 0 && ![lower isEqualToString:@"false"] && ![lower isEqualToString:@"0"];
    }
    return YES;
}

#pragma mark - Gateway Sniffer (Flag-Gated & Redacted)

- (BOOL)keyName:(NSString *)lowerKey containsAny:(NSArray<NSString *> *)needles {
    if (!lowerKey.length) return NO;
    for (NSString *n in needles) {
        if ([lowerKey containsString:n]) return YES;
    }
    return NO;
}

- (id)sanitizeJSONObject:(id)obj keyName:(NSString *)keyName depth:(NSInteger)depth {
    if (!obj || obj == [NSNull null]) return [NSNull null];
    if (depth > 8) return @"<MAX_DEPTH>";

    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        NSUInteger sampleCount = MIN(arr.count, (NSUInteger)2);
        NSMutableArray *samples = [NSMutableArray arrayWithCapacity:sampleCount];
        for (NSUInteger i = 0; i < sampleCount; i++) {
            [samples addObject:[self sanitizeJSONObject:arr[i] keyName:keyName depth:depth + 1]];
        }
        return @{
            @"_type": @"array",
            @"_count": @(arr.count),
            @"_samples": samples
        };
    }

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *outDict = [NSMutableDictionary dictionaryWithCapacity:dict.count];
        for (id rawKey in dict) {
            NSString *k = [rawKey isKindOfClass:[NSString class]] ? rawKey : [rawKey description];
            outDict[k] = [self sanitizeJSONObject:dict[rawKey] keyName:k depth:depth + 1];
        }
        return outDict;
    }

    if ([obj isKindOfClass:[NSString class]]) {
        NSString *str = (NSString *)obj;
        if (str.length == 0) return @"";

        NSString *lowerKey = keyName.lowercaseString ?: @"";

        static NSArray<NSString *> *secretKeys = nil;
        static NSArray<NSString *> *phoneKeys = nil;
        static NSArray<NSString *> *phoneExcludeKeys = nil;
        static NSArray<NSString *> *personKeys = nil;
        static NSSet<NSString *> *businessNameKeys = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            secretKeys = @[@"token", @"cookie", @"secret", @"password", @"pwd", @"sign",
                           @"auth", @"session", @"idcard", @"certno", @"identity",
                           @"cardno", @"openid", @"unionid"];
            phoneKeys = @[@"mobile", @"phone", @"tel"];
            phoneExcludeKeys = @[@"type", @"code", @"status", @"rule", @"switch", @"count", @"flag", @"prefer"];
            personKeys = @[@"name", @"man", @"person", @"signer", @"sender", @"receiver", @"contact"];
            businessNameKeys = [NSSet setWithObjects:
                                @"goodsname", @"partnername", @"channelname", @"groupname",
                                @"sitename", @"stationname", @"companyname", @"feetypename",
                                @"productname", @"brandname", @"typename", @"modulename",
                                @"pagename", @"cityname", @"provincename", @"countyname",
                                @"areaname", @"townname", @"addressgroupname", @"labelname",
                                @"tagname", @"realname", @"statusname", @"paytypename",
                                @"orderlabelname", nil];
        });

        if ([self keyName:lowerKey containsAny:secretKeys]) {
            return @"<REDACTED>";
        }

        if ([self keyName:lowerKey containsAny:phoneKeys] &&
            ![self keyName:lowerKey containsAny:phoneExcludeKeys]) {
            NSString *digits = [[str componentsSeparatedByCharactersInSet:
                                 [[NSCharacterSet decimalDigitCharacterSet] invertedSet]]
                                componentsJoinedByString:@""];
            if (digits.length == 11) {
                return [NSString stringWithFormat:@"%@****%@",
                        [digits substringToIndex:3],
                        [digits substringFromIndex:7]];
            }
            return @"<MASKED_PHONE>";
        }

        if ([self keyName:lowerKey containsAny:personKeys] &&
            ![businessNameKeys containsObject:lowerKey]) {
            if (str.length > 1) {
                NSRange firstSeq = [str rangeOfComposedCharacterSequenceAtIndex:0];
                return [NSString stringWithFormat:@"%@**", [str substringWithRange:firstSeq]];
            }
            return str;
        }

        NSString *masked = str;
        if (self.mobileRegex && masked.length >= 11) {
            masked = [self.mobileRegex stringByReplacingMatchesInString:masked
                                                                options:0
                                                                  range:NSMakeRange(0, masked.length)
                                                           withTemplate:@"1XX****XXXX"];
        }
        if (masked.length > 180) {
            return [NSString stringWithFormat:@"%@... (len=%lu)",
                    [masked substringToIndex:180],
                    (unsigned long)str.length];
        }
        return masked;
    }

    if ([obj isKindOfClass:[NSNumber class]]) {
        return obj;
    }
    return [obj description] ?: @"";
}

- (id)parseAndSanitizeRequestBody:(NSData *)reqBody {
    if (!reqBody.length) return [NSNull null];

    id directJSON = [NSJSONSerialization JSONObjectWithData:reqBody options:0 error:nil];
    if (directJSON) {
        return [self sanitizeJSONObject:directJSON keyName:nil depth:0];
    }

    NSString *raw = [[NSString alloc] initWithData:reqBody encoding:NSUTF8StringEncoding];
    if (!raw.length) {
        return [NSString stringWithFormat:@"<binary len=%lu>", (unsigned long)reqBody.length];
    }

    if ([raw containsString:@"="]) {
        NSMutableDictionary *formDict = [NSMutableDictionary dictionary];
        NSArray<NSString *> *pairs = [raw componentsSeparatedByString:@"&"];
        for (NSString *pair in pairs) {
            NSRange eq = [pair rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            NSString *rawK = [pair substringToIndex:eq.location];
            NSString *rawV = [pair substringFromIndex:eq.location + 1];
            NSString *k = [[rawK stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding] ?: rawK;
            NSString *v = [[rawV stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding] ?: rawV;
            if (!k.length) continue;

            id valObj = v;
            NSString *trimmedV = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([trimmedV hasPrefix:@"{"] || [trimmedV hasPrefix:@"["]) {
                NSData *vData = [trimmedV dataUsingEncoding:NSUTF8StringEncoding];
                id nested = vData ? [NSJSONSerialization JSONObjectWithData:vData options:0 error:nil] : nil;
                if (nested) {
                    valObj = nested;
                }
            }
            formDict[k] = valObj;
        }
        if (formDict.count > 0) {
            return [self sanitizeJSONObject:formDict keyName:nil depth:0];
        }
    }

    return [self sanitizeJSONObject:raw keyName:nil depth:0];
}

- (void)recordSniffedTrafficForURL:(NSURL *)url
                        requestBody:(NSData *)reqBody
                           response:(NSURLResponse *)resp
                       responseData:(NSData *)respData {
    NSString *urlStr = url.absoluteString ?: @"";
    NSString *sig = [NSString stringWithFormat:@"%@|%lu|%lu",
                     urlStr,
                     (unsigned long)reqBody.length,
                     (unsigned long)respData.length];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    @synchronized(self) {
        NSNumber *prev = self.recentSniffSignatures[sig];
        if (prev && (now - prev.doubleValue) < 1.5) {
            return;
        }
        self.recentSniffSignatures[sig] = @(now);
        if (self.recentSniffSignatures.count > 128) {
            [self.recentSniffSignatures removeAllObjects];
            self.recentSniffSignatures[sig] = @(now);
        }
    }

    id sanitizedReq = [self parseAndSanitizeRequestBody:reqBody];

    id sanitizedResp = [NSNull null];
    if (respData.length > 0) {
        id respJSON = [NSJSONSerialization JSONObjectWithData:respData options:0 error:nil];
        if (respJSON) {
            sanitizedResp = [self sanitizeJSONObject:respJSON keyName:nil depth:0];
        } else {
            NSString *txt = [[NSString alloc] initWithData:respData encoding:NSUTF8StringEncoding];
            if (txt.length > 200) {
                txt = [NSString stringWithFormat:@"%@... (len=%lu)", [txt substringToIndex:200], (unsigned long)txt.length];
            }
            sanitizedResp = txt ?: [NSString stringWithFormat:@"<binary len=%lu>", (unsigned long)respData.length];
        }
    }

    NSInteger statusCode = [resp isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
    NSISO8601DateFormatter *isoFmt = [[NSISO8601DateFormatter alloc] init];
    NSString *ts = [isoFmt stringFromDate:[NSDate date]] ?: @"";

    NSDictionary *entry = @{
        @"ts": ts,
        @"url": urlStr,
        @"action": url.lastPathComponent ?: @"",
        @"statusCode": @(statusCode),
        @"reqBytes": @(reqBody.length),
        @"respBytes": @(respData.length),
        @"req": sanitizedReq ?: [NSNull null],
        @"resp": sanitizedResp ?: [NSNull null]
    };

    if (![NSJSONSerialization isValidJSONObject:entry]) return;
    NSData *lineData = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
    if (!lineData) return;

    NSMutableData *appendData = [lineData mutableCopy];
    [appendData appendBytes:"\n" length:1];
    NSString *path = [self sniffLogFilePath];

    dispatch_async(self.logQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [appendData writeToFile:path atomically:YES];
            return;
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (fh) {
            [fh seekToEndOfFile];
            [fh writeData:appendData];
            [fh closeFile];
        }
    });
}

#pragma mark - Response Enhancement (Pin-to-Top, Sort, Highlight — No Filtering by Default)

- (NSData *)processResponseData:(NSData *)responseData
                       response:(NSURLResponse *)response
                     requestURL:(NSURL *)requestURL
                    requestBody:(NSData *)requestBody {
    if ([self shouldSniffURL:requestURL]) {
        [self recordSniffedTrafficForURL:requestURL
                             requestBody:requestBody
                                response:response
                            responseData:responseData];
    }

    if (![self isNotDispatchURL:requestURL]) {
        return responseData;
    }

    // 通知 UI 仅在「有发未派」页面显示轻量齿轮入口
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kZTONotDispatchTriggeredNotification object:nil];
    });

    NSDictionary *cfg = [self currentConfig];
    if (![cfg[@"enabled"] boolValue]) {
        return responseData;
    }

    if (!responseData.length) return responseData;

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSUInteger incomingHash = [responseData hash];
    BOOL isDuplicateFiltered = NO;
    @synchronized(self) {
        if (self.lastFilteredLength == responseData.length &&
            self.lastFilteredHash == incomingHash &&
            (now - self.lastFilteredTime) < 2.0) {
            isDuplicateFiltered = YES;
        }
    }
    if (isDuplicateFiltered) {
        return responseData;
    }

    NSError *jsonErr = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:responseData
                                                options:NSJSONReadingMutableContainers
                                                  error:&jsonErr];
    if (jsonErr || ![parsed isKindOfClass:[NSMutableDictionary class]]) {
        [self writeLog:@"❌ JSON解析失败: %@", jsonErr.localizedDescription ?: @"非JSON对象"];
        return responseData;
    }

    NSMutableDictionary *data = (NSMutableDictionary *)parsed;
    if (![self isTruthyStatus:data[@"status"]]) {
        return responseData;
    }

    id resultObj = data[@"result"];
    if (![resultObj isKindOfClass:[NSArray class]]) {
        return responseData;
    }

    BOOL pinUnmatchedToTop = (cfg[@"pinUnmatchedToTop"] == nil) ? YES : [cfg[@"pinUnmatchedToTop"] boolValue];
    BOOL sortByPriority = [cfg[@"sortByPriority"] boolValue];
    BOOL highlightInList = [cfg[@"highlightInList"] boolValue];
    double heavyThreshold = [cfg[@"heavyWeightThreshold"] doubleValue];
    if (heavyThreshold <= 0.0 || isnan(heavyThreshold)) heavyThreshold = 3.0;

    NSArray *resultArray = (NSArray *)resultObj;
    NSUInteger originalCount = resultArray.count;
    NSArray<NSString *> *includeWords = [self activeIncludeWords];
    NSString *flagText = [self extractFlagTextFromRequestBody:requestBody];

    NSMutableArray<NSMutableDictionary *> *matchedBills = [NSMutableArray array];
    NSMutableArray<NSMutableDictionary *> *unmatchedBills = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *timelyBills = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *vasBills = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *heavyBills = [NSMutableArray array];

    // 先分类与统计（在修改 receiveAddress 之前完成匹配，避免角标干扰）
    for (id obj in resultArray) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *item = [obj isKindOfClass:[NSMutableDictionary class]] ? obj : [obj mutableCopy];

        BOOL isArea = [self isAreaMatchedBill:item withKeywords:includeWords];
        BOOL isTimely = [self isTimelinessBill:item];
        BOOL isVas = [self isValueAddedBill:item];
        double w = [self billWeightForItem:item];
        BOOL isHeavy = (w > heavyThreshold);

        if (isArea) {
            [matchedBills addObject:item];
        } else {
            [unmatchedBills addObject:item];
        }
        if (isTimely) [timelyBills addObject:item];
        if (isVas) [vasBills addObject:item];
        if (isHeavy) [heavyBills addObject:item];
    }

    NSComparator priorityComparator = ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger sa = ([self isTimelinessBill:a] ? 4 : 0) +
                       ([self isValueAddedBill:a] ? 2 : 0) +
                       ([self billWeightForItem:a] > heavyThreshold ? 1 : 0);
        NSInteger sb = ([self isTimelinessBill:b] ? 4 : 0) +
                       ([self isValueAddedBill:b] ? 2 : 0) +
                       ([self billWeightForItem:b] > heavyThreshold ? 1 : 0);
        if (sb != sa) {
            return (sb > sa) ? NSOrderedDescending : NSOrderedAscending;
        }
        double wa = [self billWeightForItem:a];
        double wb = [self billWeightForItem:b];
        if (wb > wa) return NSOrderedDescending;
        if (wb < wa) return NSOrderedAscending;
        return NSOrderedSame;
    };

    NSComparator weightDescComparator = ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double wa = [self billWeightForItem:a];
        double wb = [self billWeightForItem:b];
        if (wb > wa) return NSOrderedDescending;
        if (wb < wa) return NSOrderedAscending;
        return NSOrderedSame;
    };

    if (sortByPriority) {
        [unmatchedBills sortUsingComparator:priorityComparator];
        [matchedBills sortUsingComparator:priorityComparator];
    }
    [timelyBills sortUsingComparator:weightDescComparator];
    [vasBills sortUsingComparator:weightDescComparator];
    [heavyBills sortUsingComparator:weightDescComparator];

    // 全部保留不过滤：不在关键词列表里的包裹（unmatchedBills）固定置顶显示在最上方
    NSMutableArray<NSMutableDictionary *> *finalBills = [NSMutableArray arrayWithCapacity:originalCount];
    if (pinUnmatchedToTop) {
        [finalBills addObjectsFromArray:unmatchedBills];
        [finalBills addObjectsFromArray:matchedBills];
    } else {
        [finalBills addObjectsFromArray:unmatchedBills];
        [finalBills addObjectsFromArray:matchedBills];
        if (sortByPriority) {
            [finalBills sortUsingComparator:priorityComparator];
        }
    }

    // 在列表响应中追加高亮标签与角标（先记录原始地址用于 Bark，再写入高亮展示）
    NSArray<NSDictionary *> *matchedForNotify = [self shallowCopyBills:matchedBills];
    NSArray<NSDictionary *> *unmatchedForNotify = [self shallowCopyBills:unmatchedBills];
    NSArray<NSDictionary *> *timelyForNotify = [self shallowCopyBills:timelyBills];
    NSArray<NSDictionary *> *vasForNotify = [self shallowCopyBills:vasBills];
    NSArray<NSDictionary *> *heavyForNotify = [self shallowCopyBills:heavyBills];

    if (highlightInList) {
        NSSet *unmatchedPtrSet = [NSSet setWithArray:unmatchedBills];
        for (NSMutableDictionary *item in finalBills) {
            BOOL isUnmatched = [unmatchedPtrSet containsObject:item];
            BOOL isTimely = [self isTimelinessBill:item];
            BOOL isVas = [self isValueAddedBill:item];
            BOOL isHeavy = ([self billWeightForItem:item] > heavyThreshold);
            [self applyHighlightToBill:item isUnmatched:isUnmatched isTimely:isTimely isVas:isVas isHeavy:isHeavy];
        }
    }

    data[@"result"] = finalBills;

    NSError *serializeErr = nil;
    NSData *enhancedData = [NSJSONSerialization dataWithJSONObject:data options:0 error:&serializeErr];
    if (serializeErr || !enhancedData) {
        [self writeLog:@"❌ 增强后 JSON 序列化失败: %@", serializeErr.localizedDescription];
        return responseData;
    }

    NSString *summary = [NSString stringWithFormat:@"⚠️非片区置顶:%lu | ⚡时效:%lu | 💎增值:%lu | ⚖️重件(>%.1fkg):%lu | 片区内:%lu | 共%lu (%@)",
                         (unsigned long)unmatchedBills.count,
                         (unsigned long)timelyBills.count,
                         (unsigned long)vasBills.count,
                         heavyThreshold,
                         (unsigned long)heavyBills.count,
                         (unsigned long)matchedBills.count,
                         (unsigned long)originalCount,
                         flagText];

    @synchronized(self) {
        self.latestSummary = summary;
        self.lastFilteredLength = enhancedData.length;
        self.lastFilteredHash = [enhancedData hash];
        self.lastFilteredTime = [[NSDate date] timeIntervalSince1970];
    }

    [self writeLog:@"✅ 列表增强完成: %@", summary];

    if (originalCount > 0) {
        [self dispatchSummaryWithConfig:cfg
                          originalCount:originalCount
                           matchedBills:matchedForNotify
                         unmatchedBills:unmatchedForNotify
                            timelyBills:timelyForNotify
                               vasBills:vasForNotify
                             heavyBills:heavyForNotify
                         heavyThreshold:heavyThreshold
                               flagText:flagText];
    }

    return enhancedData;
}

- (NSArray<NSDictionary *> *)shallowCopyBills:(NSArray<NSDictionary *> *)bills {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray arrayWithCapacity:bills.count];
    for (NSDictionary *b in bills) {
        [out addObject:[b copy]];
    }
    return out;
}

#pragma mark - Notification, Toast & Bark

- (void)dispatchSummaryWithConfig:(NSDictionary *)cfg
                    originalCount:(NSUInteger)originalCount
                     matchedBills:(NSArray<NSDictionary *> *)matchedBills
                   unmatchedBills:(NSArray<NSDictionary *> *)unmatchedBills
                      timelyBills:(NSArray<NSDictionary *> *)timelyBills
                         vasBills:(NSArray<NSDictionary *> *)vasBills
                       heavyBills:(NSArray<NSDictionary *> *)heavyBills
                   heavyThreshold:(double)heavyThreshold
                         flagText:(NSString *)flagText {
    BOOL enableToast = [cfg[@"enableInAppToast"] boolValue];
    BOOL enableBark = [cfg[@"enableBark"] boolValue];
    BOOL enableLocal = [cfg[@"enableLocalNotify"] boolValue];
    NSString *barkKey = [cfg[@"barkKey"] isKindOfClass:[NSString class]] ? cfg[@"barkKey"] : @"";

    NSMutableString *body = [NSMutableString string];

    // 顶端优先展示不在关键词列表里的包裹
    if (unmatchedBills.count > 0) {
        [body appendFormat:@"⚠️ 非关键词包裹 (%lu条，已置顶显示):\n", (unsigned long)unmatchedBills.count];
        for (NSUInteger i = 0; i < MIN(unmatchedBills.count, (NSUInteger)15); i++) {
            NSDictionary *b = unmatchedBills[i];
            [body appendFormat:@"%lu. %@ | %@\n   %@\n",
             (unsigned long)(i + 1),
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@"无单号"],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@"无地址"]];
        }
        if (unmatchedBills.count > 15) {
            [body appendFormat:@"... 及其他 %lu 条\n", (unsigned long)(unmatchedBills.count - 15)];
        }
        [body appendString:@"\n"];
    } else {
        [body appendString:@"✅ 非关键词包裹: 0条\n\n"];
    }

    if (timelyBills.count > 0) {
        [body appendFormat:@"⚡ 时效件 (%lu条):\n", (unsigned long)timelyBills.count];
        for (NSUInteger i = 0; i < MIN(timelyBills.count, (NSUInteger)10); i++) {
            NSDictionary *b = timelyBills[i];
            [body appendFormat:@"%lu. %@ | %@\n   %@\n",
             (unsigned long)(i + 1),
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@"无单号"],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@"无地址"]];
        }
        [body appendString:@"\n"];
    }

    if (vasBills.count > 0) {
        [body appendFormat:@"💎 增值件 (%lu条):\n", (unsigned long)vasBills.count];
        for (NSUInteger i = 0; i < MIN(vasBills.count, (NSUInteger)10); i++) {
            NSDictionary *b = vasBills[i];
            [body appendFormat:@"%lu. %@ | %@\n   %@\n",
             (unsigned long)(i + 1),
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@"无单号"],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@"无地址"]];
        }
        [body appendString:@"\n"];
    }

    if (heavyBills.count > 0) {
        [body appendFormat:@"⚖️ 重件 >%gkg (%lu条，由重到轻):\n", heavyThreshold, (unsigned long)heavyBills.count];
        for (NSUInteger i = 0; i < MIN(heavyBills.count, (NSUInteger)15); i++) {
            NSDictionary *b = heavyBills[i];
            NSString *prod = @"";
            id prodList = b[@"productList"];
            if ([prodList isKindOfClass:[NSArray class]] && [(NSArray *)prodList count] > 0) {
                prod = [NSString stringWithFormat:@" [%@]", [(NSArray *)prodList componentsJoinedByString:@", "]];
            }
            [body appendFormat:@"%lu. %@ | %@%@\n   %@\n",
             (unsigned long)(i + 1),
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@"无单号"],
             prod,
             [self stringValueForBill:b key:@"receiveAddress" fallback:@"无地址"]];
        }
        [body appendString:@"\n"];
    }

    [body appendString:@"══════════════════════════\n"];
    [body appendFormat:@"📊 共%lu条 | ⚠️非片区:%lu | ⚡时效:%lu | 💎增值:%lu | ⚖️重件:%lu | 片区内:%lu | %@",
     (unsigned long)originalCount,
     (unsigned long)unmatchedBills.count,
     (unsigned long)timelyBills.count,
     (unsigned long)vasBills.count,
     (unsigned long)heavyBills.count,
     (unsigned long)matchedBills.count,
     flagText];

    // 剪贴板整理（优先放非关键词包裹清单）
    NSMutableString *clipText = [NSMutableString string];
    if (unmatchedBills.count > 0) {
        [clipText appendString:@"【非关键词包裹清单】\n"];
        for (NSDictionary *b in unmatchedBills) {
            [clipText appendFormat:@"%@ | %@ | %@\n",
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@""],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@""]];
        }
        [clipText appendString:@"\n"];
    }
    if (timelyBills.count > 0) {
        [clipText appendString:@"【时效件】\n"];
        for (NSDictionary *b in timelyBills) {
            [clipText appendFormat:@"%@ | %@ | %@\n",
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@""],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@""]];
        }
        [clipText appendString:@"\n"];
    }
    if (vasBills.count > 0) {
        [clipText appendString:@"【增值件】\n"];
        for (NSDictionary *b in vasBills) {
            [clipText appendFormat:@"%@ | %@ | %@\n",
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@""],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@""]];
        }
        [clipText appendString:@"\n"];
    }
    if (heavyBills.count > 0) {
        [clipText appendFormat:@"【重件>%gkg】\n", heavyThreshold];
        for (NSDictionary *b in heavyBills) {
            [clipText appendFormat:@"%@ | %@ | %@\n",
             [self formatWeightForItem:b],
             [self stringValueForBill:b key:@"billCode" fallback:@""],
             [self stringValueForBill:b key:@"receiveAddress" fallback:@""]];
        }
        [clipText appendString:@"\n"];
    }

    NSMutableString *barkTitle = [NSMutableString stringWithString:@"中通未派件"];
    if (unmatchedBills.count > 0) [barkTitle appendFormat:@" ⚠️非片区:%lu", (unsigned long)unmatchedBills.count];
    if (timelyBills.count > 0) [barkTitle appendFormat:@" ⚡时效:%lu", (unsigned long)timelyBills.count];
    if (vasBills.count > 0) [barkTitle appendFormat:@" 💎增值:%lu", (unsigned long)vasBills.count];
    if (heavyBills.count > 0) [barkTitle appendFormat:@" ⚖️重件:%lu", (unsigned long)heavyBills.count];
    [barkTitle appendFormat:@" (共%lu)", (unsigned long)originalCount];

    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *finalBody = [body stringByTrimmingCharactersInSet:ws];
    NSString *finalClip = [clipText stringByTrimmingCharactersInSet:ws];

    if (enableToast) {
        NSString *toastSub = [NSString stringWithFormat:@"⚠️非片区:%lu | ⚡时效:%lu | 💎增值:%lu | ⚖️重件:%lu | 共%lu (%@)",
                              (unsigned long)unmatchedBills.count,
                              (unsigned long)timelyBills.count,
                              (unsigned long)vasBills.count,
                              (unsigned long)heavyBills.count,
                              (unsigned long)originalCount,
                              flagText];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showInAppToastWithTitle:@"有发未派已置顶排序" subtitle:toastSub];
        });
    }

    if (enableLocal) {
        [self sendLocalNotificationWithTitle:barkTitle subtitle:flagText body:finalBody];
    }

    if (enableBark && barkKey.length > 0) {
        [self sendBarkWithKey:barkKey title:barkTitle body:finalBody copyText:finalClip];
    }
}

- (void)sendBarkWithKey:(NSString *)barkKey title:(NSString *)title body:(NSString *)body copyText:(NSString *)copyText {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.day.app/%@", barkKey]];
    if (!url) return;

    NSMutableDictionary *payload = [@{
        @"title": title ?: @"中通未派件",
        @"body": body ?: @"",
        @"group": kBarkGroup,
        @"copy": copyText ?: @"",
        @"icon": kBarkIcon
    } mutableCopy];
    if (kBarkTTL > 0) {
        payload[@"ttl"] = @(kBarkTTL);
    }

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!jsonData) return;

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = jsonData;
    [NSURLProtocol setProperty:@YES forKey:kZTOInternalRequestPropertyKey inRequest:req];

    NSURLSessionDataTask *task = [self.internalSession dataTaskWithRequest:req
                                                         completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            [self writeLog:@"❌ Bark 推送失败: %@", error.localizedDescription];
        } else {
            [self writeLog:@"✅ Bark 推送成功"];
        }
    }];
    [task resume];
}

- (void)sendLocalNotificationWithTitle:(NSString *)title subtitle:(NSString *)subtitle body:(NSString *)body {
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                          completionHandler:^(BOOL granted, NSError *error) {
        if (!granted) return;
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = title ?: @"中通未派件";
        if (subtitle.length) content.subtitle = subtitle;
        content.body = body ?: @"";
        content.sound = [UNNotificationSound defaultSound];

        UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:[NSUUID UUID].UUIDString
                                                                          content:content
                                                                          trigger:nil];
        [center addNotificationRequest:req withCompletionHandler:nil];
    }];
}

- (void)showInAppToastWithTitle:(NSString *)title subtitle:(NSString *)subtitle {
    UIWindow *keyWin = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState == UISceneActivationStateForegroundActive) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) {
                    keyWin = w;
                    break;
                }
            }
            if (!keyWin) keyWin = ((UIWindowScene *)scene).windows.firstObject;
            if (keyWin) break;
        }
    }
    if (!keyWin) {
        keyWin = [UIApplication sharedApplication].keyWindow;
    }
    if (!keyWin) return;

    CGFloat topInset = keyWin.safeAreaInsets.top;
    CGFloat width = MIN(keyWin.bounds.size.width - 28.0, 380.0);
    UIView *toast = [[UIView alloc] initWithFrame:CGRectMake((keyWin.bounds.size.width - width) / 2.0, topInset + 8.0, width, 56.0)];
    toast.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.86];
    toast.layer.cornerRadius = 14.0;
    toast.layer.masksToBounds = YES;
    toast.alpha = 0.0;
    toast.userInteractionEnabled = NO;

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 8.0, width - 28.0, 20.0)];
    titleLabel.text = title;
    titleLabel.textColor = [UIColor whiteColor];
    titleLabel.font = [UIFont boldSystemFontOfSize:14.0];

    UILabel *subLabel = [[UILabel alloc] initWithFrame:CGRectMake(14.0, 29.0, width - 28.0, 18.0)];
    subLabel.text = subtitle;
    subLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    subLabel.font = [UIFont systemFontOfSize:11.5];

    [toast addSubview:titleLabel];
    [toast addSubview:subLabel];
    [keyWin addSubview:toast];

    [UIView animateWithDuration:0.25 animations:^{
        toast.alpha = 1.0;
    } completion:^(BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                toast.alpha = 0.0;
            } completion:^(BOOL finished2) {
                [toast removeFromSuperview];
            }];
        });
    }];
}

@end
