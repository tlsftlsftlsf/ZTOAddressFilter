#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZTOConfigUI : NSObject

+ (void)installFloatingEntry;
+ (void)handleViewControllerDidAppear:(UIViewController *)vc;
+ (void)presentConfigPanel;

@end

NS_ASSUME_NONNULL_END
