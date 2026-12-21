#import <UIKit/UIKit.h>

@interface RSBState : NSObject
@property (nonatomic, copy) NSString *time;
@property (nonatomic, copy) NSString *carrier;
@property (nonatomic) NSInteger cellBars;   // 0...5, -1 = inconnu
@property (nonatomic) NSInteger wifiLevel;  // 0 = absent, 1...3
@property (nonatomic) NSInteger battery;    // 0...100, -1 = inconnu
@property (nonatomic) BOOL charging;
- (NSString *)fingerprint;
@end

@interface RSBBarView : UIView
@property (nonatomic, strong) RSBState *state;
@property (nonatomic, strong) UIColor *foreground;
@end
