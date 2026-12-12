//
// Copyright © 2026 Turing Software, LLC. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Requests for the built-in StikJIT helper.
///
/// JIT is enabled from a separate app extension because a process cannot attach a debugger to itself.
@protocol JITHelperProtocol <NSObject>

- (void)enableJIT:(int32_t)pid pairingData:(NSData *)pairingData forceScript:(BOOL)forceScript completion:(void (^)(BOOL success, NSString * _Nullable message))completion;

- (void)terminate;

@end

NS_ASSUME_NONNULL_END
