/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include "config.h"

#include "TestPageHarness.h"

#include <WebCore/ExceptionOr.h>
#include <cstdio>
#include <cstdlib>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <unistd.h>
#include <wtf/AutodrainedPool.h>
#include <wtf/MonotonicTime.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/URL.h>
#include <wtf/Variant.h>
#include <wtf/Vector.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringBuilder.h>
#include <wtf/text/WTFString.h>

#if ENABLE(APPLE_PAY)
#include <WebCore/ApplePayLineItem.h>
#include <WebCore/ApplePayPaymentContact.h>
#include <WebCore/ApplePayPaymentRequest.h>
#include <WebCore/ApplePaySession.h>
#include <WebCore/ApplePaySessionPaymentRequest.h>
#include <WebCore/ApplePayShippingMethod.h>
#include <WebCore/CertificateInfo.h>
#include <WebCore/DocumentLoader.h>
#include <WebCore/FrameLoader.h>
#include <WebCore/PaymentContact.h>
#include <WebCore/PaymentCoordinator.h>
#include <WebCore/PaymentCoordinatorClient.h>
#include <WebCore/PaymentRequestValidator.h>
#include <WebCore/ResourceResponse.h>
#include <WebCore/UserGestureIndicator.h>
#endif

#if ENABLE(WEB_AUTHN)
#include <WebCore/DigitalCredentialsRequestDataBuilder.h>
#include <WebCore/SecurityOriginData.h>
#include <WebCore/ValidatedOpenID4VPRequest.h>
#endif

// One TEST per benchmark shape of the payments code: PaymentRequestValidator::validate over a full request and its
// error paths, the PaymentContact conversions in both directions, and DigitalCredentialsRequestDataBuilder::build at
// each size of request list. Each calls the production entry point and checks a digest of everything it observed
// (the result, the exception code and message, the converted fields). With WEBKIT_RUN_BENCHMARKS set it then repeats
// the pass a fixed number of times and prints the time taken.
//
// ApplePaySessionConvert runs ApplePaySession::create over a Page whose PaymentCoordinator has a stand-in client, and
// OpenID4VPLimits calls the limit check of a validated request through its exported forwarder. Shapes that need the UI
// process (ProxyShowHide) or a JS context (PaymentRequestConstruct) are not here.
//
// Each expected checksum is the digest of one pass's outputs. A test given kUnrecorded prints
// "<Name>: UNRECORDED checksum=<digest>" instead, so a new checksum can be recorded from a build of the C++ validator.

namespace TestWebKitAPI {

namespace PaymentsBenchmark {

using namespace WebCore;

// Stands for a checksum not yet recorded.
static constexpr uint64_t kUnrecorded = 0;

class Hash {
public:
    void add(uint64_t value)
    {
        for (unsigned shift = 0; shift < 64; shift += 8) {
            m_state ^= (value >> shift) & 0xff;
            m_state *= 0x100000001b3ULL;
        }
    }
    void addFlag(bool flag) { add(flag ? 1 : 0); }
    void add(const String& string)
    {
        addFlag(string.isNull());
        add(static_cast<uint64_t>(string.length()));
        for (unsigned i = 0; i < string.length(); ++i)
            add(static_cast<uint64_t>(string[i]));
    }
    uint64_t value() const { return m_state; }

private:
    uint64_t m_state { 0xcbf29ce484222325ULL };
};

// Runs the pass once and checks it, then with WEBKIT_RUN_BENCHMARKS repeats it. `bytes` is the input size of one pass.
template<typename Pass>
static void run(ASCIILiteral name, size_t bytes, uint64_t expected, unsigned passes, Pass&& pass)
{
    // Each pass runs in its own pool: the PassKit and Foundation objects a pass autoreleases are freed with it, so the
    // timed loop does not grow the thread's pool.
    uint64_t checksum = 0;
    {
        WTF::AutodrainedPool pool;
        checksum = pass();
    }
    if (expected == kUnrecorded)
        SAFE_PRINTF("%s: UNRECORDED checksum=%016llx bytes=%zu\n", name, static_cast<unsigned long long>(checksum), bytes);
    EXPECT_EQ(expected, checksum);
    if (!getenv("WEBKIT_RUN_BENCHMARKS") || getenv("WEBKIT_BENCH_SETUP_ONLY"))
        return;

    unsigned mismatches = 0;
    auto start = MonotonicTime::now();
    for (unsigned i = 0; i < passes; ++i) {
        WTF::AutodrainedPool pool;
        if (pass() != checksum)
            ++mismatches;
    }
    Seconds elapsed = MonotonicTime::now() - start;
    EXPECT_EQ(0u, mismatches);
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, elapsed.milliseconds(),
        static_cast<double>(bytes) * passes / elapsed.microseconds(), static_cast<unsigned long long>(checksum));
}

static void hash(Hash& digest, const ExceptionOr<void>& result)
{
    digest.addFlag(result.hasException());
    if (result.hasException()) {
        digest.add(static_cast<uint64_t>(result.exception().code()));
        digest.add(result.exception().message());
    }
}

// A generator that is the same on every run and every build.
class Random {
public:
    explicit Random(uint64_t seed)
        : m_state(seed)
    {
    }
    uint32_t next()
    {
        m_state = m_state * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<uint32_t>(m_state >> 33);
    }
    uint32_t below(uint32_t limit) { return next() % limit; }

private:
    uint64_t m_state;
};

#if ENABLE(APPLE_PAY)

static String decimalAmount(Random& random)
{
    return makeString(random.below(5000), '.', pad('0', 2, random.below(100)));
}

static ApplePayShippingMethod shippingMethod(unsigned index, String amount)
{
    ApplePayShippingMethod method;
    method.label = makeString("Shipping method "_s, index);
    method.detail = makeString("Arrives in "_s, index % 9 + 1, " business days"_s);
    method.amount = WTF::move(amount);
    method.identifier = makeString("method-"_s, index);
    return method;
}

static size_t requestSize(const ApplePaySessionPaymentRequest& request)
{
    size_t size = request.countryCode().length() + request.currencyCode().length() + request.total().label.length() + request.total().amount.length();
    for (auto& network : request.supportedNetworks())
        size += network.length();
    for (auto& method : request.shippingMethods())
        size += method.label.length() + method.detail.length() + method.amount.length() + method.identifier.length();
    for (auto& country : request.supportedCountries())
        size += country.length();
    return size;
}

// A request that passes every check, with `shippingMethodCount` shipping methods.
static ApplePaySessionPaymentRequest validRequest(unsigned shippingMethodCount, String countryCode, String currencyCode)
{
    Random random(0x70617973 + shippingMethodCount);
    ApplePaySessionPaymentRequest request;
    request.setVersion(15);
    request.setCountryCode(WTF::move(countryCode));
    request.setCurrencyCode(WTF::move(currencyCode));
    request.setSupportedNetworks({ "amex"_s, "discover"_s, "masterCard"_s, "visa"_s, "maestro"_s, "jcb"_s, "interac"_s, "girocard"_s });
    ApplePaySessionPaymentRequest::MerchantCapabilities capabilities;
    capabilities.supports3DS = true;
    capabilities.supportsCredit = true;
    capabilities.supportsDebit = true;
    request.setMerchantCapabilities(capabilities);
    ApplePayLineItem total;
    total.label = "Total"_s;
    total.amount = decimalAmount(random);
    request.setTotal(total);
    Vector<ApplePayShippingMethod> methods;
    for (unsigned i = 0; i < shippingMethodCount; ++i)
        methods.append(shippingMethod(i, decimalAmount(random)));
    request.setShippingMethods(methods);
    request.setSupportedCountries({ "US"_s, "CA"_s, "GB"_s, "FR"_s, "DE"_s, "JP"_s, "AU"_s, "BR"_s });
    return request;
}

// A request that passes every check but one: the amount of its last shipping method is negative, so the validator reads
// every amount and then fails.
static ApplePaySessionPaymentRequest requestWithNegativeLastShippingAmount(unsigned shippingMethodCount)
{
    auto request = validRequest(shippingMethodCount, "US"_s, "USD"_s);
    auto methods = request.shippingMethods();
    methods.last().amount = "-1"_s;
    request.setShippingMethods(methods);
    return request;
}

static constexpr OptionSet<PaymentRequestValidator::Field> allFields {
    PaymentRequestValidator::Field::MerchantCapabilities,
    PaymentRequestValidator::Field::SupportedNetworks,
    PaymentRequestValidator::Field::CountryCode,
    PaymentRequestValidator::Field::CurrencyCode,
    PaymentRequestValidator::Field::Total,
    PaymentRequestValidator::Field::ShippingMethods,
};

static void validateRepeatedly(const ApplePaySessionPaymentRequest& request, OptionSet<PaymentRequestValidator::Field> fields, unsigned repeats, Hash& digest)
{
    for (unsigned i = 0; i < repeats; ++i)
        hash(digest, PaymentRequestValidator::validate(request, fields));
}

#endif // ENABLE(APPLE_PAY)

// With WEBKIT_RUN_BENCHMARKS, prints the time from the process's creation to here: the exec, the load of every framework
// the process links (WebCore, and with it PassKit) and its initialisers, which a build that links more has more of.
TEST(PaymentsBench, StartUp)
{
    if (!getenv("WEBKIT_RUN_BENCHMARKS") || getenv("WEBKIT_BENCH_SETUP_ONLY"))
        return;
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc info { };
    size_t size = sizeof(info);
    ASSERT_EQ(0, sysctl(mib, 4, &info, &size, nullptr, 0));
    struct timeval now { };
    gettimeofday(&now, nullptr);
    struct timeval started = info.kp_proc.p_un.__p_starttime;
    double elapsed = (now.tv_sec - started.tv_sec) * 1000.0 + (now.tv_usec - started.tv_usec) / 1000.0;
    SAFE_PRINTF("StartUp: %.1f ms 0.0 MB/s checksum=0\n", elapsed);
}

#if ENABLE(APPLE_PAY)

// A full v15 request validated: 100 validations in a pass, and 4 of a request whose last shipping method fails, so the
// failure's code and message are in the checksum and the passes stay the success path. 1,100 passes.
TEST(PaymentsBench, ValidatorRun)
{
    auto request = validRequest(16, "US"_s, "USD"_s);
    auto failing = requestWithNegativeLastShippingAmount(16);
    run("ValidatorRun"_s, requestSize(request) * 100 + requestSize(failing) * 4, 0x52f2a79800656765ULL, 1100, [&] {
        Hash digest;
        validateRepeatedly(request, allFields, 100, digest);
        validateRepeatedly(failing, allFields, 4, digest);
        return digest.value();
    });
}

// The capacities of the shipping-method list: one, and 256. Each pass also validates a request whose last method fails.
TEST(PaymentsBench, ValidatorRunShipping1)
{
    auto request = validRequest(1, "US"_s, "USD"_s);
    auto failing = requestWithNegativeLastShippingAmount(1);
    run("ValidatorRunShipping1"_s, requestSize(request) * 100 + requestSize(failing) * 4, 0x52f2a79800656765ULL, 2400, [&] {
        Hash digest;
        validateRepeatedly(request, allFields, 100, digest);
        validateRepeatedly(failing, allFields, 4, digest);
        return digest.value();
    });
}

TEST(PaymentsBench, ValidatorRunShipping256)
{
    auto request = validRequest(256, "US"_s, "USD"_s);
    auto failing = requestWithNegativeLastShippingAmount(256);
    run("ValidatorRunShipping256"_s, requestSize(request) * 10 + requestSize(failing), 0xa67b98d222b124a6ULL, 1000, [&] {
        Hash digest;
        validateRepeatedly(request, allFields, 10, digest);
        validateRepeatedly(failing, allFields, 1, digest);
        return digest.value();
    });
}

// Codes at the far end of the ICU lists, where the country and currency walks are longest, and a first-entry pair. Two
// requests also fail after a walk: an unknown country, and a known country with an unknown currency.
TEST(PaymentsBench, ValidatorRunCodeWalks)
{
    auto late = validRequest(1, "ZW"_s, "ZWL"_s);
    auto early = validRequest(1, "AD"_s, "AED"_s);
    auto unknownCountry = validRequest(1, "ZZ"_s, "ZWL"_s);
    auto unknownCurrency = validRequest(1, "ZW"_s, "ZZZ"_s);
    run("ValidatorRunCodeWalks"_s, (requestSize(late) + requestSize(early)) * 50 + (requestSize(unknownCountry) + requestSize(unknownCurrency)) * 5, 0xabb59f83a5d933b2ULL, 3000, [&] {
        Hash digest;
        validateRepeatedly(late, allFields, 50, digest);
        validateRepeatedly(early, allFields, 50, digest);
        validateRepeatedly(unknownCountry, allFields, 5, digest);
        validateRepeatedly(unknownCurrency, allFields, 5, digest);
        return digest.value();
    });
}

// Each field checked alone, and the empty set, so a check order or a missed field shows.
TEST(PaymentsBench, ValidatorRunFieldSubsets)
{
    auto request = validRequest(16, "US"_s, "USD"_s);
    run("ValidatorRunFieldSubsets"_s, requestSize(request) * 70, 0x592b9c4f52d9fee5ULL, 11000, [&] {
        Hash digest;
        validateRepeatedly(request, { }, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::MerchantCapabilities, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::SupportedNetworks, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::CountryCode, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::CurrencyCode, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::Total, 10, digest);
        validateRepeatedly(request, PaymentRequestValidator::Field::ShippingMethods, 10, digest);
        return digest.value();
    });
}

// Every way the validator fails or quietly accepts, the first failure winning: the error path of each check.
TEST(PaymentsBench, ValidatorRunErrors)
{
    Vector<ApplePaySessionPaymentRequest> requests;
    auto add = [&](auto&& mutate) {
        auto request = validRequest(4, "US"_s, "USD"_s);
        mutate(request);
        requests.append(WTF::move(request));
    };
    ApplePaySessionPaymentRequest::MerchantCapabilities noCapabilities;
    add([](auto& request) {
        request.setCountryCode(String());
    });
    add([](auto& request) {
        request.setCountryCode(emptyString());
    });
    add([](auto& request) {
        request.setCountryCode("XX"_s);
    });
    add([](auto& request) {
        request.setCountryCode("us"_s);
    });
    add([](auto& request) {
        request.setCurrencyCode(String());
    });
    add([](auto& request) {
        request.setCurrencyCode("ABC"_s);
    });
    add([](auto& request) {
        request.setSupportedNetworks({ });
    });
    add([&](auto& request) {
        request.setMerchantCapabilities(noCapabilities);
    });
    add([](auto& request) {
        ApplePayLineItem total;
        total.amount = "1.00"_s;
        request.setTotal(total);
    });
    add([](auto& request) {
        ApplePayLineItem total;
        total.label = "Total"_s;
        request.setTotal(total);
    });
    add([](auto& request) {
        ApplePayLineItem total;
        total.label = "Total"_s;
        total.amount = "-5.00"_s;
        request.setTotal(total);
    });
    add([](auto& request) {
        ApplePayLineItem total;
        total.label = "Total"_s;
        total.amount = "not a number"_s;
        request.setTotal(total);
    });
    add([](auto& request) {
        Vector<ApplePayShippingMethod> methods { shippingMethod(0, "1.00"_s), shippingMethod(1, "-2.00"_s) };
        request.setShippingMethods(methods);
    });
    add([](auto& request) {
        Vector<ApplePayShippingMethod> methods { shippingMethod(0, "-0.50"_s) };
        request.setShippingMethods(methods);
    });
    add([](auto& request) {
        request.setSupportedCountries({ "US"_s, "QQ"_s });
    });
    add([](auto& request) {
        request.setCountryCode(String());
        request.setCurrencyCode("ABC"_s);
    });
    size_t bytes = 0;
    for (auto& request : requests)
        bytes += requestSize(request) * 10;
    run("ValidatorRunErrors"_s, bytes, 0xefa7db57421636c5ULL, 3400, [&] {
        Hash digest;
        for (auto& request : requests)
            validateRepeatedly(request, allFields, 10, digest);
        return digest.value();
    });
}

static ApplePayPaymentContact fullContact(unsigned index)
{
    ApplePayPaymentContact contact;
    contact.phoneNumber = makeString("+1 408 555 "_s, pad('0', 4, index));
    contact.emailAddress = makeString("customer"_s, index, "@example.com"_s);
    contact.givenName = "Jane"_s;
    contact.familyName = makeString("Appleseed-"_s, index);
    contact.phoneticGivenName = "jein"_s;
    contact.phoneticFamilyName = "apparusiido"_s;
    contact.addressLines = Vector<String> { makeString(index, " Infinite Loop"_s), "Building 4"_s, "Suite 100"_s };
    contact.subLocality = "Downtown"_s;
    contact.locality = "Cupertino"_s;
    contact.postalCode = "95014"_s;
    contact.subAdministrativeArea = "Santa Clara County"_s;
    contact.administrativeArea = "CA"_s;
    contact.country = "United States"_s;
    contact.countryCode = "US"_s;
    return contact;
}

static ApplePayPaymentContact minimalContact()
{
    ApplePayPaymentContact contact;
    contact.givenName = "Jane"_s;
    contact.familyName = "Appleseed"_s;
    return contact;
}

// A string of the given UTF-16 code units, which an ASCIILiteral cannot hold.
static String wide(std::initializer_list<char16_t> units)
{
    StringBuilder builder;
    for (auto unit : units)
        builder.append(unit);
    return builder.toString();
}

static ApplePayPaymentContact wideContact()
{
    ApplePayPaymentContact contact;
    contact.givenName = wide({ 0x5C71, 0x7530 });
    contact.familyName = wide({ 0x592A, 0x90CE });
    contact.phoneticGivenName = wide({ 0x3084, 0x307E, 0x3060 });
    contact.phoneticFamilyName = wide({ 0x305F, 0x308D, 0x3046 });
    contact.addressLines = Vector<String> { wide({ 0x6771, 0x4EAC, 0x90FD, 0x6E0B, 0x8C37, 0x533A, ' ', '1', '-', '2', '-', '3' }) };
    contact.locality = wide({ 0x6E0B, 0x8C37, 0x533A });
    contact.administrativeArea = wide({ 0x6771, 0x4EAC, 0x90FD });
    contact.postalCode = "150-0002"_s;
    contact.country = wide({ 0x65E5, 0x672C });
    contact.countryCode = "JP"_s;
    return contact;
}

static size_t contactSize(const ApplePayPaymentContact& contact)
{
    size_t size = contact.phoneNumber.length() + contact.emailAddress.length() + contact.givenName.length() + contact.familyName.length()
        + contact.phoneticGivenName.length() + contact.phoneticFamilyName.length() + contact.subLocality.length() + contact.locality.length()
        + contact.postalCode.length() + contact.subAdministrativeArea.length() + contact.administrativeArea.length() + contact.country.length()
        + contact.countryCode.length();
    if (contact.addressLines) {
        for (auto& line : *contact.addressLines)
            size += line.length();
    }
    return size;
}

static void hash(Hash& digest, const ApplePayPaymentContact& contact)
{
    digest.add(contact.phoneNumber);
    digest.add(contact.emailAddress);
    digest.add(contact.givenName);
    digest.add(contact.familyName);
    digest.add(contact.phoneticGivenName);
    digest.add(contact.phoneticFamilyName);
    digest.addFlag(!!contact.addressLines);
    if (contact.addressLines) {
        digest.add(static_cast<uint64_t>(contact.addressLines->size()));
        for (auto& line : *contact.addressLines)
            digest.add(line);
    }
    digest.add(contact.subLocality);
    digest.add(contact.locality);
    digest.add(contact.postalCode);
    digest.add(contact.subAdministrativeArea);
    digest.add(contact.administrativeArea);
    digest.add(contact.country);
    digest.add(contact.countryCode);
}

// The DOM contact to a PKContact and back, at the versions that differ (3 adds the address lines, 14 the phonetic names),
// for a full contact, a name only and a contact in wide characters; the localized form as well.
TEST(PaymentsBench, ContactConversion)
{
    Vector<ApplePayPaymentContact> contacts { fullContact(1), minimalContact(), wideContact(), fullContact(4242) };
    size_t bytes = 0;
    for (auto& contact : contacts)
        bytes += contactSize(contact) * 3;
    run("ContactConversion"_s, bytes, 0x705a9a2a5fdf8fa3ULL, 4800, [&] {
        Hash digest;
        for (unsigned version : { 3u, 14u, 15u }) {
            for (auto& contact : contacts) {
                auto converted = PaymentContact::fromApplePayPaymentContact(version, contact);
                hash(digest, converted.toApplePayPaymentContact(version));
                auto localized = converted.toLocalizedApplePayPaymentContact(version);
                hash(digest, static_cast<const ApplePayPaymentContact&>(localized));
                digest.add(localized.localizedName);
                digest.add(localized.localizedPhoneticName);
            }
        }
        return digest.value();
    });
}

namespace {

// A PaymentCoordinatorClient that accepts the networks of the benchmark's requests and shows no UI.
class StandInPaymentCoordinatorClient final : public PaymentCoordinatorClient, public RefCounted<StandInPaymentCoordinatorClient> {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(StandInPaymentCoordinatorClient);
public:
    static Ref<StandInPaymentCoordinatorClient> create() { return adoptRef(*new StandInPaymentCoordinatorClient); }

    void ref() const final { RefCounted::ref(); }
    void deref() const final { RefCounted::deref(); }

private:
    StandInPaymentCoordinatorClient() = default;

    std::optional<String> validatedPaymentNetwork(const String& network) const final { return network; }
    bool canMakePayments() final { return false; }
    void canMakePaymentsWithActiveCard(const String&, const String&, CompletionHandler<void(bool)>&& completionHandler) final { completionHandler(false); }
    void openPaymentSetup(const String&, const String&, CompletionHandler<void(bool)>&& completionHandler) final { completionHandler(false); }
    bool showPaymentUI(const URL&, const Vector<URL>&, const ApplePaySessionPaymentRequest&) final { return false; }
    void completeMerchantValidation(const PaymentMerchantSession&) final { }
    void completeShippingMethodSelection(std::optional<ApplePayShippingMethodUpdate>&&) final { }
    void completeShippingContactSelection(std::optional<ApplePayShippingContactUpdate>&&) final { }
    void completePaymentMethodSelection(std::optional<ApplePayPaymentMethodUpdate>&&) final { }
#if ENABLE(APPLE_PAY_COUPON_CODE)
    void completeCouponCodeChange(std::optional<ApplePayCouponCodeUpdate>&&) final { }
#endif
    void completePaymentSession(ApplePayPaymentAuthorizationResult&&) final { }
    void abortPaymentSession() final { }
    void cancelPaymentSession() final { }
};

// A top-level document of a test page, in a frame whose active document loader holds an https response with a
// certificate, so PaymentSession::canCreateSession accepts it, and whose PaymentCoordinator has the stand-in client.
class PaymentPage {
public:
    PaymentPage()
        : m_harness(TestPageHarness::create())
    {
        m_harness.page().setPaymentCoordinator(PaymentCoordinator::create(StandInPaymentCoordinatorClient::create()));
        ResourceResponse response { URL { "https://example.com/checkout"_s }, String { "text/html"_s }, 0, String { "UTF-8"_s } };
        response.setCertificateInfo(CertificateInfo { });
        RefPtr loader = m_harness.frame().loader().activeDocumentLoader();
        RELEASE_ASSERT(loader);
        loader->setResponse(WTF::move(response));
    }

    Document& document() { return m_harness.document(); }

private:
    TestPageHarness m_harness;
};

} // namespace

static void hashRequest(Hash& digest, const ApplePaySessionPaymentRequest& request, bool withContacts)
{
    digest.add(static_cast<uint64_t>(request.version()));
    digest.add(request.countryCode());
    digest.add(request.currencyCode());
    digest.add(static_cast<uint64_t>(request.supportedNetworks().size()));
    for (auto& network : request.supportedNetworks())
        digest.add(network);
    auto& capabilities = request.merchantCapabilities();
    digest.addFlag(capabilities.supports3DS);
    digest.addFlag(capabilities.supportsEMV);
    digest.addFlag(capabilities.supportsCredit);
    digest.addFlag(capabilities.supportsDebit);
    for (auto* fields : { &request.requiredBillingContactFields(), &request.requiredShippingContactFields() }) {
        digest.addFlag(fields->postalAddress);
        digest.addFlag(fields->phone);
        digest.addFlag(fields->email);
        digest.addFlag(fields->name);
        digest.addFlag(fields->phoneticName);
    }
    digest.add(static_cast<uint64_t>(request.shippingType()));
    digest.add(static_cast<uint64_t>(request.requester()));
    digest.add(static_cast<uint64_t>(request.total().type));
    digest.add(request.total().label);
    digest.add(request.total().amount);
    digest.add(static_cast<uint64_t>(request.lineItems().size()));
    for (auto& item : request.lineItems()) {
        digest.add(static_cast<uint64_t>(item.type));
        digest.add(item.label);
        digest.add(item.amount);
    }
    digest.add(static_cast<uint64_t>(request.shippingMethods().size()));
    for (auto& method : request.shippingMethods()) {
        digest.add(method.label);
        digest.add(method.detail);
        digest.add(method.amount);
        digest.add(method.identifier);
    }
    digest.add(static_cast<uint64_t>(request.supportedCountries().size()));
    for (auto& country : request.supportedCountries())
        digest.add(country);
    digest.add(request.applicationData());
    if (withContacts) {
        hash(digest, request.billingContact().toApplePayPaymentContact(request.version()));
        hash(digest, request.shippingContact().toApplePayPaymentContact(request.version()));
    }
}

static void hashSession(Hash& digest, const ExceptionOr<Ref<ApplePaySession>>& result, bool withContacts)
{
    digest.addFlag(result.hasException());
    if (result.hasException()) {
        digest.add(static_cast<uint64_t>(result.exception().code()));
        digest.add(result.exception().message());
        return;
    }
    hashRequest(digest, result.returnValue()->paymentRequest(), withContacts);
}

static ApplePayLineItem lineItem(unsigned index, String amount)
{
    ApplePayLineItem item;
    item.label = makeString("Item "_s, index);
    item.amount = WTF::move(amount);
    return item;
}

// A request as the page's script builds it, with `lineItemCount` line items and `shippingMethodCount` shipping methods.
static ApplePayPaymentRequest pagePaymentRequest(unsigned lineItemCount, unsigned shippingMethodCount, bool withContacts)
{
    Random random(0x73657373 + lineItemCount * 131 + shippingMethodCount);
    ApplePayPaymentRequest request;
    request.countryCode = "US"_s;
    request.currencyCode = "USD"_s;
    request.merchantCapabilities = { ApplePayMerchantCapability::Supports3DS, ApplePayMerchantCapability::SupportsCredit, ApplePayMerchantCapability::SupportsDebit };
    request.supportedNetworks = { "amex"_s, "discover"_s, "masterCard"_s, "visa"_s, "maestro"_s, "jcb"_s, "interac"_s, "girocard"_s };
    request.supportedCountries = { "US"_s, "CA"_s, "GB"_s, "FR"_s, "DE"_s, "JP"_s, "AU"_s, "BR"_s };
    request.requiredBillingContactFields = Vector<ApplePayContactField> { ApplePayContactField::Name, ApplePayContactField::Email, ApplePayContactField::PostalAddress };
    request.requiredShippingContactFields = Vector<ApplePayContactField> { ApplePayContactField::Name, ApplePayContactField::Phone, ApplePayContactField::Email, ApplePayContactField::PostalAddress, ApplePayContactField::PhoneticName };
    if (withContacts) {
        request.billingContact = fullContact(1);
        request.shippingContact = fullContact(2);
    }
    request.applicationData = "order-4242"_s;
    request.total = lineItem(0, decimalAmount(random));
    request.total.label = "Total"_s;
    if (lineItemCount) {
        Vector<ApplePayLineItem> items;
        for (unsigned i = 0; i < lineItemCount; ++i)
            items.append(lineItem(i + 1, decimalAmount(random)));
        request.lineItems = WTF::move(items);
    }
    if (shippingMethodCount) {
        Vector<ApplePayShippingMethod> methods;
        for (unsigned i = 0; i < shippingMethodCount; ++i)
            methods.append(shippingMethod(i, decimalAmount(random)));
        request.shippingMethods = WTF::move(methods);
    }
    return request;
}

static size_t pageRequestSize(const ApplePayPaymentRequest& request)
{
    size_t size = request.countryCode.length() + request.currencyCode.length() + request.total.label.length() + request.total.amount.length() + request.applicationData.length();
    for (auto& network : request.supportedNetworks)
        size += network.length();
    for (auto& country : request.supportedCountries)
        size += country.length();
    if (request.lineItems) {
        for (auto& item : *request.lineItems)
            size += item.label.length() + item.amount.length();
    }
    if (request.shippingMethods) {
        for (auto& method : *request.shippingMethods)
            size += method.label.length() + method.detail.length() + method.amount.length() + method.identifier.length();
    }
    if (request.billingContact)
        size += contactSize(*request.billingContact);
    if (request.shippingContact)
        size += contactSize(*request.shippingContact);
    return size;
}

struct SessionInput {
    unsigned version { 15 };
    ApplePayPaymentRequest request;
    bool withContacts { false };
};

// ApplePaySession::create over requests that convert (at versions 2, 3 and 15, small and large) and requests that fail
// in each stage: the version, the networks, the capabilities, a total, a line item, a shipping method, the country.
TEST(PaymentsBench, ApplePaySessionConvert)
{
    PaymentPage page;
    Vector<SessionInput> inputs;
    auto add = [&](unsigned version, ApplePayPaymentRequest&& request, bool withContacts) {
        inputs.append(SessionInput { version, WTF::move(request), withContacts });
    };
    add(15, pagePaymentRequest(8, 4, false), false);
    add(15, pagePaymentRequest(0, 1, false), false);
    add(15, pagePaymentRequest(64, 64, true), true);
    add(3, pagePaymentRequest(2, 2, true), true);
    add(2, pagePaymentRequest(2, 2, false), false);
    add(16, pagePaymentRequest(8, 4, false), false);
    add(0, pagePaymentRequest(8, 4, false), false);
    {
        auto request = pagePaymentRequest(8, 4, false);
        request.total.amount = "12.3.4"_s;
        add(15, WTF::move(request), false);
    }
    {
        auto request = pagePaymentRequest(8, 4, false);
        (*request.lineItems)[5].amount = "abc"_s;
        add(15, WTF::move(request), false);
    }
    {
        auto request = pagePaymentRequest(8, 4, false);
        (*request.shippingMethods)[2].amount = "-1.00"_s;
        add(15, WTF::move(request), false);
    }
    {
        auto request = pagePaymentRequest(8, 4, false);
        request.supportedNetworks = { };
        add(15, WTF::move(request), false);
    }
    {
        auto request = pagePaymentRequest(8, 4, false);
        request.merchantCapabilities = { };
        add(15, WTF::move(request), false);
    }
    {
        auto request = pagePaymentRequest(8, 4, false);
        request.countryCode = "XX"_s;
        add(15, WTF::move(request), false);
    }
    size_t bytes = 0;
    for (auto& input : inputs)
        bytes += pageRequestSize(input.request);

    auto convertAll = [&] {
        Hash digest;
        UserGestureIndicator gesture { IsProcessingUserGesture::Yes, &page.document() };
        for (auto& input : inputs) {
            auto request = input.request;
            hashSession(digest, ApplePaySession::create(page.document(), input.version, WTF::move(request)), input.withContacts);
        }
        return digest.value();
    };
    {
        // The first input converts, the version-16 one does not: a page that is not accepted would fail every input alike.
        UserGestureIndicator gesture { IsProcessingUserGesture::Yes, &page.document() };
        EXPECT_FALSE(ApplePaySession::create(page.document(), 15, pagePaymentRequest(8, 4, false)).hasException());
        EXPECT_TRUE(ApplePaySession::create(page.document(), 16, pagePaymentRequest(8, 4, false)).hasException());
    }
    run("ApplePaySessionConvert"_s, bytes, 0xe57fa2275c37b79dULL, 8000, convertAll);
}

#endif // ENABLE(APPLE_PAY)

#if ENABLE(WEB_AUTHN)

struct DigitalCredentialsInput {
    Vector<std::optional<ValidatedDigitalCredentialRequest>> validated;
    Vector<UnvalidatedDigitalCredentialRequest> raw;
    size_t bytes { 0 };
};

// `count` requests in page order: a mobile document every fourth, OpenID4VP of the three protocols otherwise, and a
// request that did not validate every seventh.
static DigitalCredentialsInput digitalCredentialsInput(unsigned count)
{
    DigitalCredentialsInput input;
    for (unsigned i = 0; i < count; ++i) {
        String name = makeString("request-"_s, i);
        input.bytes += name.length();
        if (i % 4 == 3) {
            input.validated.append(i % 7 == 6 ? std::optional<ValidatedDigitalCredentialRequest> { } : std::optional<ValidatedDigitalCredentialRequest> { ValidatedMobileDocumentRequest { } });
            input.raw.append(MobileDocumentRequest { name, "encryption-info"_s });
            continue;
        }
        DigitalCredentialPresentationProtocol protocol = DigitalCredentialPresentationProtocol::Openid4vpV1Unsigned;
        if (i % 4 == 1)
            protocol = DigitalCredentialPresentationProtocol::Openid4vpV1Signed;
        input.validated.append(i % 7 == 6 ? std::optional<ValidatedDigitalCredentialRequest> { } : std::optional<ValidatedDigitalCredentialRequest> { ValidatedOpenID4VPRequest { protocol, { } } });
        if (protocol == DigitalCredentialPresentationProtocol::Openid4vpV1Signed)
            input.raw.append(OpenID4VPSignedRequest { name });
        else
            input.raw.append(OpenID4VPUnsignedRequest { name });
    }
    return input;
}

static String rawRequestText(const UnvalidatedDigitalCredentialRequest& request)
{
    return WTF::switchOn(request,
        [](const MobileDocumentRequest& request) -> String {
            return request.deviceRequest;
        },
        [](const OpenID4VPSignedRequest& request) -> String {
            return request.request;
        },
        [](const OpenID4VPMultisignedRequest& request) -> String {
            return request.payload;
        },
        [](const OpenID4VPUnsignedRequest& request) -> String {
            return request.requestJSON;
        });
}

static uint64_t buildAndHash(const DigitalCredentialsInput& input, unsigned repeats)
{
    auto origin = SecurityOriginData::fromURL(URL { "https://example.com/"_s });
    DigitalCredentialsSecurityOriginData origins { origin, origin };
    Hash digest;
    for (unsigned repeat = 0; repeat < repeats; ++repeat) {
        auto validated = input.validated;
        auto raw = input.raw;
        auto result = DigitalCredentialsRequestDataBuilder::build(WTF::move(validated), origins, WTF::move(raw));
        digest.addFlag(result.hasException());
        if (result.hasException()) {
            digest.add(static_cast<uint64_t>(result.exception().code()));
            digest.add(result.exception().message());
            continue;
        }
        auto [requestData, rawRequests] = result.releaseReturnValue();
        digest.add(static_cast<uint64_t>(requestData.requests.size()));
        for (auto& request : requestData.requests) {
            digest.add(static_cast<uint64_t>(request.index()));
            if (auto* openID4VP = std::get_if<ValidatedOpenID4VPRequest>(&request))
                digest.add(static_cast<uint64_t>(openID4VP->protocol));
        }
        digest.add(static_cast<uint64_t>(rawRequests.size()));
        for (auto& request : rawRequests) {
            digest.add(static_cast<uint64_t>(request.index()));
            digest.add(rawRequestText(request));
        }
    }
    return digest.value();
}

// The list the page sent, 32 requests: the OpenID4VP limit's size, with the entries that did not validate left out.
TEST(PaymentsBench, DigitalCredentialsBuild)
{
    auto input = digitalCredentialsInput(32);
    run("DigitalCredentialsBuild"_s, input.bytes * 200, 0xa54b6d46b28da225ULL, 1600, [&] {
        return buildAndHash(input, 200);
    });
}

TEST(PaymentsBench, DigitalCredentialsBuild1)
{
    auto input = digitalCredentialsInput(1);
    run("DigitalCredentialsBuild1"_s, input.bytes * 2000, 0xd0b30a3488764d25ULL, 3400, [&] {
        return buildAndHash(input, 2000);
    });
}

// Past the limit: only the first maxOpenID4VPRequestCount OpenID4VP requests are presented, the rest skipped.
TEST(PaymentsBench, DigitalCredentialsBuild4096)
{
    auto input = digitalCredentialsInput(4096);
    run("DigitalCredentialsBuild4096"_s, input.bytes, 0x4d6e8c92723e40ccULL, 7300, [&] {
        return buildAndHash(input, 1);
    });
}

// Validation that did not account for every request: the error path.
TEST(PaymentsBench, DigitalCredentialsBuildMismatch)
{
    auto input = digitalCredentialsInput(32);
    input.validated.removeLast();
    run("DigitalCredentialsBuildMismatch"_s, input.bytes * 200, 0x871498be7aaf5725ULL, 8500, [&] {
        return buildAndHash(input, 200);
    });
}

struct LimitsInput {
    ValidatedOpenID4VPRequestObject request;
    size_t elements { 0 };
};

static String repeated(unsigned length)
{
    Vector<Latin1Character> characters(length, [](size_t) {
        return Latin1Character { 'a' };
    });
    return String { characters.span() };
}

// Each verifier identity counts three elements, each credential set without options one.
static LimitsInput identitiesAndSets(unsigned identityCount, unsigned setCount)
{
    LimitsInput input;
    for (unsigned i = 0; i < identityCount; ++i)
        input.request.verifierIdentities.append({ "x509_san_dns"_s, makeString("verifier-"_s, i), { } });
    for (unsigned i = 0; i < setCount; ++i)
        input.request.credentialSets.append({ { }, true });
    input.elements = identityCount * 3 + setCount;
    return input;
}

static LimitsInput longIdentifiers(unsigned count, unsigned length)
{
    LimitsInput input;
    auto identifier = repeated(length);
    for (unsigned i = 0; i < count; ++i)
        input.request.verifierIdentities.append({ String { }, identifier, { } });
    input.elements = count * 3;
    return input;
}

// A request as a wallet would see it: credentials with claim paths, values and claim sets.
static LimitsInput richRequest(unsigned credentialCount)
{
    LimitsInput input;
    for (unsigned i = 0; i < credentialCount; ++i) {
        OpenID4VPCredentialQuery credential;
        credential.identifier = makeString("credential-"_s, i);
        credential.format = i % 2 ? OpenID4VPCredentialFormat::DcSdJwt : OpenID4VPCredentialFormat::MsoMdoc;
        credential.documentType = "org.iso.18013.5.1.mDL"_s;
        credential.verifiableCredentialTypes = { "https://credentials.example.com/identity"_s, "https://credentials.example.com/age"_s };
        credential.trustedAuthorities.append({ OpenID4VPTrustedAuthorityType::AuthorityKeyIdentifier, { "s9tIpPmhxdiuNkHMEWNpYim8S8Y"_s } });
        for (unsigned claimIndex = 0; claimIndex < 4; ++claimIndex) {
            OpenID4VPClaimsQuery claim;
            claim.identifier = makeString("claim-"_s, claimIndex);
            claim.path = { String { "org.iso.18013.5.1"_s }, String { "family_name"_s }, OpenID4VPAllArrayElements { }, uint64_t { 0 } };
            claim.values = { String { "Doe"_s }, int64_t { 42 }, true };
            credential.claims.append(WTF::move(claim));
        }
        credential.claimSets = { { "claim-0"_s, "claim-1"_s }, { "claim-2"_s, "claim-3"_s } };
        input.request.credentials.append(WTF::move(credential));
    }
    input.request.credentialSets.append({ { { "credential-0"_s }, { "credential-1"_s } }, true });
    input.elements = credentialCount * 50 + 4;
    return input;
}

// The checks the validator runs on a request: the 4,096-element and 1 MiB limits, each at its edge and one past it,
// then requests of realistic size either side of the element limit.
TEST(PaymentsBench, OpenID4VPLimits)
{
    Vector<LimitsInput> inputs;
    inputs.append(identitiesAndSets(1365, 1));
    inputs.append(identitiesAndSets(1365, 2));
    inputs.append(identitiesAndSets(0, 0));
    inputs.append(identitiesAndSets(32, 4));
    inputs.append(longIdentifiers(1, maxOpenID4VPRequestDataLength));
    inputs.append(longIdentifiers(1, maxOpenID4VPRequestDataLength + 1));
    inputs.append(longIdentifiers(16, maxOpenID4VPRequestDataLength / 16));
    {
        auto input = longIdentifiers(16, maxOpenID4VPRequestDataLength / 16);
        input.request.verifierIdentities.append({ String { }, "x"_s, { } });
        input.elements += 3;
        inputs.append(WTF::move(input));
    }
    inputs.append(richRequest(1));
    inputs.append(richRequest(40));
    inputs.append(richRequest(81));
    inputs.append(richRequest(82));
    inputs.append(richRequest(142));

    size_t bytes = 0;
    for (auto& input : inputs)
        bytes += input.elements;

    run("OpenID4VPLimits"_s, bytes * 200, 0xed43bfcce05c8625ULL, 750, [&] {
        Hash digest;
        for (unsigned repeat = 0; repeat < 200; ++repeat) {
            for (auto& input : inputs)
                digest.addFlag(openID4VPRequestIsWithinLimits(input.request));
        }
        return digest.value();
    });
}

#endif // ENABLE(WEB_AUTHN)

} // namespace PaymentsBenchmark

} // namespace TestWebKitAPI
