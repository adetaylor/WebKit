// Copyright (C) 2015 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.ContentExtensionError
internal import wtf

typealias ContentExtensionError = WebCore.ContentExtensions.ContentExtensionError

/// Why a rule list does not compile.
struct ContentExtensionCompileError: Error {
    let code: ContentExtensionError
}

extension WebCore.ContentExtensions {
    /// The message of a rule list compile error, as `std::error_code::message()` gives it; empty for `None` and for a
    /// value that is not an error.
    @cxx
    @implementation
    public static func contentExtensionErrorMessage(_ error: WebCore.ContentExtensions.ContentExtensionError) -> WTF.String {
        WTF.String(swiftString: message(error))
    }

    private static func message(_ error: WebCore.ContentExtensions.ContentExtensionError) -> Swift.String {
        switch error {
        case .JSONInvalid:
            "Failed to parse the JSON String."
        case .JSONTopLevelStructureNotAnArray:
            "Invalid input, the top level structure is not an array."
        case .JSONInvalidObjectInTopLevelArray:
            "Invalid object in the top level array."
        case .JSONInvalidRule:
            "Invalid rule."
        case .JSONInvalidRuleIdentifier:
            "Invalid rule identifier, which must be an integer."
        case .JSONContainsNoRules:
            "Empty extension."
        case .JSONInvalidTrigger:
            "Invalid trigger object."
        case .JSONInvalidURLFilterInTrigger:
            "Invalid url-filter object."
        case .JSONInvalidTriggerFlagsArray:
            "Invalid trigger flags array."
        case .JSONInvalidStringInTriggerFlagsArray:
            "Invalid string in the trigger flags array."
        case .JSONInvalidAction:
            "Invalid action object."
        case .JSONInvalidActionType:
            "Invalid action type."
        case .JSONInvalidCSSDisplayNoneActionType:
            "Invalid css-display-none action type. Requires a selector."
        case .JSONInvalidRegex:
            "Invalid or unsupported regular expression."
        case .JSONInvalidConditionList:
            "Invalid list of if-domain, unless-domain, if-top-url, or unless-top-url conditions."
        case .JSONTooManyRules:
            "Too many rules in JSON array."
        case .JSONInvalidRequestMethod:
            "The request-method string must be \"get\", \"head\", \"options\", \"trace\", \"put\", \"delete\", \"post\", \"patch\", or \"connect\"."
        case .JSONDomainNotLowerCaseASCII:
            "Domains must be lower case ASCII. Use punycode to encode non-ASCII characters."
        case .JSONMultipleConditions:
            "A trigger cannot have more than one condition (if-domain, unless-domain, if-top-url, or unless-top-url)"
        case .JSONInvalidNotification:
            "A notify action must have a string notification"
        case .ErrorWritingSerializedNFA:
            "Internal I/O error"
        case .JSONRedirectMissing:
            "A redirect action must have a redirect member"
        case .JSONRemoveParametersNotStringArray:
            "A remove-parameters value must be an array of strings"
        case .JSONAddOrReplaceParametersNotArray:
            "An add-or-replace-parameters value must be an array"
        case .JSONAddOrReplaceParametersKeyValueNotADictionary:
            "Members of the add-or-replace-parameters array must be a dictionary"
        case .JSONAddOrReplaceParametersKeyValueMissingKeyString:
            "Members of the add-or-replace-parameters array must contain a key that is a string"
        case .JSONAddOrReplaceParametersKeyValueMissingValueString:
            "Members of the add-or-replace-parameters array must contain a value that is a string"
        case .JSONRedirectExtensionPathDoesNotStartWithSlash:
            "A redirect extension path must start with a slash"
        case .JSONRedirectURLSchemeInvalid:
            "A redirect url scheme must be a valid scheme"
        case .JSONRedirectToJavaScriptURL:
            "A redirect url can't have a scheme of javascript"
        case .JSONRedirectURLInvalid:
            "A redirect url must be valid"
        case .JSONRedirectInvalidType:
            "A redirect must have a member named \"extension-path\", \"regex-substitution\", \"transform\" or \"url\""
        case .JSONRedirectInvalidPort:
            "A redirect port must be either empty or a number between 0 and 65535, inclusive"
        case .JSONRedirectInvalidQuery:
            "A redirect query must either be empty or begin with '?'"
        case .JSONRedirectInvalidFragment:
            "A redirect fragment must either be empty or begin with '#'"
        case .JSONModifyHeadersInvalidOperation:
            "A modify-headers operation must have an operation that is either \"set\", \"append\", or \"remove\""
        case .JSONModifyHeadersInfoNotADictionary:
            "A modify-headers operation must be a dictionary"
        case .JSONModifyHeadersMissingOperation:
            "A modify-headers operation must have an operation"
        case .JSONModifyHeadersMissingHeader:
            "A modify-headers operation must have a header"
        case .JSONModifyHeadersMissingValue:
            "A modify-headers operation of \"set\" or \"append\" must have a value"
        case .JSONModifyHeadersNotArray:
            "A headers member must be an array"
        case .JSONModifyHeadersInvalidPriority:
            "A priority must be a positive integer"
        default:
            ""
        }
    }
}
