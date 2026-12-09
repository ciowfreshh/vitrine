#import <UIKit/UIKit.h>

@class SGModRow;
SGModRow *SGChatGPTSettingsRow(void);
void SGChatGPTPresentResult(UIViewController *presenter, NSString *title, NSString *message);
void SGOpenChatGPTPromptEditor(void);

void SGChatGPTConfirmRetranslation(UIViewController *presenter, dispatch_block_t start);
