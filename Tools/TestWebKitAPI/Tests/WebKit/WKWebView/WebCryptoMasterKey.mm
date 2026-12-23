/*
 * Copyright (C) 2019 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

#import "config.h"

#import "ArgumentCodersCocoa.h"
#import "Helpers/PlatformUtilities.h"
#import "Helpers/Test.h"
#import <WebKit/WKNavigationDelegatePrivate.h>
#import <WebKit/WKPreferencesPrivate.h>
#import <WebKit/WKWebsiteDataStorePrivate.h>
#import <WebKit/_WKWebsiteDataStoreConfiguration.h>
#import <WebKit/_WKWebsiteDataStoreDelegate.h>
#import <wtf/darwin/DispatchExtras.h>
#import <wtf/text/WTFString.h>

static bool receivedMessage = false;
static String gMessage;
static bool masterKeyCalled = false;

@interface WebCryptoMasterKeyNavigationDelegate : NSObject <WKNavigationDelegate, WKUIDelegate>
@end

@implementation WebCryptoMasterKeyNavigationDelegate

- (NSData *)_webCryptoMasterKeyForWebView:(WKWebView *)webView
{
    masterKeyCalled = true;
    return nil;
}

- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completionHandler
{
    gMessage = message;
    receivedMessage = true;
    completionHandler();
}

@end

namespace TestWebKitAPI {

TEST(WebKit, WebCryptoNilMasterKey)
{
    RetainPtr<NSURL> testURL = [NSBundle.test_resourcesBundle URLForResource:@"navigation-client-default-crypto" withExtension:@"html"];

    RetainPtr webView = adoptNS([[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 320, 500)]);
    RetainPtr delegate = adoptNS([[WebCryptoMasterKeyNavigationDelegate alloc] init]);
    [webView setNavigationDelegate:delegate.get()];
    [webView setUIDelegate:delegate.get()];

    [webView loadRequest:[NSURLRequest requestWithURL:testURL.get()]];
    Util::run(&receivedMessage);
    EXPECT_WK_STREQ("DataCloneError", gMessage);
    EXPECT_TRUE(masterKeyCalled);
}

} // namespace TestWebKitAPI

@interface OffMainThreadWebsiteDataStoreDelegate : NSObject <_WKWebsiteDataStoreDelegate>
@property (nonatomic, assign) BOOL invokedMasterKeyOffMain;
@property (nonatomic, assign) BOOL invokedQuotaOffMain;
@end

@implementation OffMainThreadWebsiteDataStoreDelegate

- (void)webCryptoMasterKey:(void (^)(NSData *))completionHandler
{
    dispatch_async(globalDispatchQueueSingleton(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        self.invokedMasterKeyOffMain = !NSThread.isMainThread;
        uint8_t keyBytes[16] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
        completionHandler([NSData dataWithBytes:keyBytes length:sizeof(keyBytes)]);
    });
}

- (void)requestStorageSpace:(NSURL *)mainFrameURL frameOrigin:(NSURL *)frameURL quota:(NSUInteger)quota currentSize:(NSUInteger)currentSize spaceRequired:(NSUInteger)spaceRequired decisionHandler:(void (^)(unsigned long long))decisionHandler
{
    dispatch_async(globalDispatchQueueSingleton(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        self.invokedQuotaOffMain = !NSThread.isMainThread;
        decisionHandler(quota + spaceRequired + 65536);
    });
}

@end

namespace TestWebKitAPI {

TEST(WebKit, WebsiteDataStoreDelegateOffMainThreadCallbacks)
{
    receivedMessage = false;
    gMessage = String();

    RetainPtr tempDirectory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString] isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:tempDirectory.get() withIntermediateDirectories:YES attributes:nil error:nil];

    RetainPtr storeConfig = adoptNS([[_WKWebsiteDataStoreConfiguration alloc] initWithDirectory:tempDirectory.get()]);
    [storeConfig setPerOriginStorageQuota:1024];
    [storeConfig setTotalQuotaRatio:nil];
    [storeConfig setOriginQuotaRatio:nil];

    RetainPtr dataStore = adoptNS([[WKWebsiteDataStore alloc] _initWithConfiguration:storeConfig.get()]);
    RetainPtr storeDelegate = adoptNS([[OffMainThreadWebsiteDataStoreDelegate alloc] init]);
    [dataStore set_delegate:storeDelegate.get()];

    RetainPtr webViewConfig = adoptNS([[WKWebViewConfiguration alloc] init]);
    [webViewConfig setWebsiteDataStore:dataStore.get()];
    auto preferences = [webViewConfig preferences];
    preferences._fileSystemAccessEnabled = YES;
    preferences._storageAPIEnabled = YES;

    RetainPtr webView = adoptNS([[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 320, 500) configuration:webViewConfig.get()]);
#if PLATFORM(MAC)
    EXPECT_TRUE(IPC::verifyPageClientIndependentSwiftRefCountForTesting(webView.get()));
#endif
    RetainPtr navDelegate = adoptNS([[WebCryptoMasterKeyNavigationDelegate alloc] init]);
    [webView setNavigationDelegate:navDelegate.get()];
    [webView setUIDelegate:navDelegate.get()];

    RetainPtr<NSURL> testURL = [NSBundle.test_resourcesBundle URLForResource:@"navigation-client-default-crypto" withExtension:@"html"];
    [webView loadRequest:[NSURLRequest requestWithURL:testURL.get()]];
    Util::run(&receivedMessage);
    EXPECT_TRUE([storeDelegate invokedMasterKeyOffMain]);

    __block bool storageQuotaFinished = false;
    NSString *quotaScript = @"const root = await navigator.storage.getDirectory();"
        "const fh = await root.getFileHandle('quota.bin', { create: true });"
        "const w = await fh.createWritable();"
        "await w.write(new Uint8Array(4096));"
        "await w.close();"
        "return 'ok';";
    [webView callAsyncJavaScript:quotaScript arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id result, NSError *error) {
        EXPECT_NULL(error);
        EXPECT_WK_STREQ(@"ok", (NSString *)result);
        storageQuotaFinished = true;
    }];
    Util::run(&storageQuotaFinished);
    EXPECT_TRUE([storeDelegate invokedQuotaOffMain]);

    [dataStore _terminateNetworkProcess];
    webView = nil;
    dataStore = nil;
    [[NSFileManager defaultManager] removeItemAtURL:tempDirectory.get() error:nil];
}

TEST(WebKit, MappedImageAssetNSDataIsolatesSharedMemoryMutation)
{
#if ENABLE(GPU_PROCESS_MODEL) && ENABLE(GPU_PROCESS_WEBGPU_SWIFT)
    static constexpr size_t byteCount = 64;
    RefPtr senderMemory = WebCore::SharedMemory::allocate(byteCount);
    ASSERT_TRUE(senderMemory);

    auto writableBytes = senderMemory->mutableSpan();
    std::ranges::fill(writableBytes, 0xAA);

    auto readOnlyHandle = senderMemory->createHandle(WebCore::SharedMemory::Protection::ReadOnly);
    ASSERT_TRUE(readOnlyHandle.has_value());

    RetainPtr<NSData> copiedData = IPC::createMappedImageAssetNSDataForTesting(WTF::move(*readOnlyHandle), 8, 8);
    ASSERT_TRUE(copiedData);
    ASSERT_EQ([copiedData length], byteCount);

    // Simulate a compromised sender mutating its writable mapping concurrently after GPUProcess creates NSData.
    std::ranges::fill(writableBytes, 0x55);

    auto snapshot = span(copiedData.get());
    for (uint8_t byte : snapshot)
        EXPECT_EQ(byte, 0xAAu);
#endif
}

TEST(WebKit, ReadOnlySharedMemoryCopyIsolatesSenderMutation)
{
    EXPECT_TRUE(IPC::verifyReadOnlySharedMemoryCopyIsolatesMutationForTesting());
}

TEST(WebKit, SwiftIPCCodingAndModelSafetyGuards)
{
    EXPECT_TRUE(IPC::verifySwiftIPCCodingAndModelSafetyForTesting());
}

TEST(WebKit, NetworkCacheRetainedCopySurvivesOwnerReset)
{
    EXPECT_TRUE(IPC::verifyNetworkCacheRetainedCopySurvivesResetForTesting());
}


} // namespace TestWebKitAPI
