import Foundation
import Testing
@testable import AIDataOwnershipCore

// More types of API keys, and random values behind a name. All keys are fake:
// they are put together here from the same few random pieces.

@Suite("More API keys")
struct MoreAPIKeysTests {
    private static let mixed = "q7Wm2Lk9Vb4Nc8Xz1Rt6Yp3Sd5Fg0HjKaQeTu"
    private static let hex32 = "888ca15d83733f8d3cdee5f59b82e69c"
    private static func random(_ length: Int) -> String { String(String(repeating: mixed, count: 1 + length / mixed.count).prefix(length)) }
    private static func hex(_ length: Int) -> String { String(String(repeating: hex32, count: 1 + length / 32).prefix(length)) }

    private func scan(_ text: String) -> [String] {
        Scanner(detectors: AIDataOwnershipCore.defaultDetectors)
            .scan([Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: [Message(id: "u", role: .user, text: text, createdAt: nil)])])
            .map { "\($0.kind.rawValue) \(text[$0.range])" }
    }

    // MARK: Keys with a clear shape

    static let shapes: [String] = [
        "ghu_" + random(36), "ghs_" + random(36), "ghr_" + random(76), "ghs_" + random(12) + "." + random(40) + "." + random(20),
        "glpat-" + random(20), "glpat-" + random(27) + ".01.0z" + hex(7),
        "gldt-" + random(20), "glrt-" + random(20), "glrtr-" + random(20), "glcbt-" + random(20), "glptt-" + random(20), "glft-" + random(20), "glimt-" + random(20), "glagent-" + random(50), "gloas-" + random(64), "glsoat-" + random(20), "glffct-" + random(20),
        "xoxc-" + random(40), "xoxe.xoxp-1-" + random(60), "xapp-1-A0-" + random(40), "hf_" + random(34), "hf_" + "qWmLkVbNcXzRtYpSdFgHjKaQeTuIoPaSdFg",
        "SG." + random(22) + "." + random(43), "npm_" + random(36), "pypi-AgEI" + random(60), "GOCSPX-" + random(28),
        "gsk_" + random(52), "xai-" + random(80), "pplx-" + random(48), "r8_" + random(37), "whsec_" + random(32),
        "dop_v1_" + hex(64), "doo_v1_" + hex(64), "dor_v1_" + hex(64), "shpat_" + hex(32), "shpca_" + hex(32), "shppa_" + hex(32), "shpss_" + hex(32), "sb_secret_" + random(22) + "_" + random(8), "dapi" + hex(32), "dapi" + hex(32) + "-2", "ntn_" + random(46), "secret_" + random(43), "lin_api_" + random(40), "sbp_" + hex(40),
        "figd_" + random(40), "PMAK-" + hex(24) + "-" + hex(34), "pat" + random(14) + "." + hex(64), "sq0atp-" + random(22),
        "eyJhbGciOiJIUzI1NiJ9." + "eyJzdWIiOiJ1c2VyLTQ4MjEifQ." + random(43),
        "MTA1Njg3ODk5MTIzNDU2Nzg5.GxYz12." + random(38), "ODc2NTQzMjEwOTg3NjU0MzIx.GxYz12." + random(27), "MTA1Njg3ODk5MTIzNDU2Nzg5MA.GxYz12." + random(38),
    ]

    @Test(arguments: shapes)
    func keyWithAClearShape(key: String) {
        #expect(scan("here is \(key) ok") == ["apiKey \(key)"])
        #expect(scan("run(\"\(key)\")") == ["apiKey \(key)"])
        #expect(scan("It is \(key).") == ["apiKey \(key)"])
        // "xoxp-…" behind the "." was found before too.
        if !key.hasPrefix("xoxe.") { #expect(scan("x\(key)") == [], "glued to a letter") }
    }

    @Test func webhookLinks() {
        let slack = Self.random(24), discord = Self.random(68)
        #expect(scan("https://hooks.slack.com/services/T0AB12CD3/B0EF45GH6/\(slack)") == ["apiKey \(slack)"])
        #expect(scan("curl https://discord.com/api/webhooks/104829384756102938/\(discord) -d x") == ["apiKey \(discord)"])
        for host in ["hooks.slack.com/workflows", "hooks.slack.com/triggers", "hooks.slack-gov.com/services"] {
            #expect(scan("https://\(host)/T0AB12CD3/B0EF45GH6/\(slack)") == ["apiKey \(slack)"], "\(host)")
        }
        #expect(scan("https://ptb.discord.com/api/webhooks/104829384756102938/\(discord)") == ["apiKey \(discord)"])
        #expect(scan("https://canary.discordapp.com/api/v10/webhooks/104829384756102938/\(discord)") == ["apiKey \(discord)"])
    }

    @Test func amazon() {
        let id = "AKIA" + "Q7X2M4K9P1R8S5T3", secret = Self.random(18) + "/" + Self.random(20) + "+"
        #expect(scan("Access key ID,Secret access key\n\(id),\(secret)") == ["apiKey \(id)", "apiKey \(secret)"])
        #expect(scan("aws_secret_access_key = \(secret)") == ["apiKey \(secret)"])
        #expect(scan("AWS_SECRET_ACCESS_KEY=\"\(secret)\"") == ["apiKey \(secret)"])
        #expect(scan("Secret access key: \(secret)x") == ["apiKey \(secret)x"], "41 characters: not from Amazon, but a random value")
    }

    @Test func telegramBot() {
        let real = "7123456789:AA" + Self.random(33), other = "7123456:QB-" + Self.random(31)
        #expect(scan("run \(real) now") == ["apiKey \(real)"])
        #expect(scan("https://api.telegram.org/bot\(other)/getMe") == ["apiKey \(other)"])
        #expect(scan("Use this token to access the HTTP API:\n\(other)") == ["apiKey \(other)"])
        #expect(scan("the time is \(other)") == [])
        #expect(scan("my telegram: \(other)") == ["apiKey \(other)"])
        #expect(scan("botanical garden: \(other)") == [])
        #expect(scan("at the bottom: \(other)") == [])
        #expect(scan("both are \(other)") == [])
        #expect(scan("my chatbot uses \(other)") == ["apiKey \(other)"])
        #expect(scan("bot token 7123456:the_name_of_a_long_setting_in_v2") == [])
    }

    static let noKeys: [String] = [
        "hf_" + String(repeating: "x", count: 34), "npm_" + "YourTokenGoesHereAndNotInTheCode1234", "glpat-" + "your-token-goes-here", "gsk_" + String(repeating: "0", count: 52),
        "https://hooks.slack.com/services/T00000000/B00000000/" + String(repeating: "X", count: 24), "npm_config_registry_default_for_all_users", "hf_hub_download",
        "xai-grok-2-vision-latest-1212-preview-for-developers", "pplx-70b-online-for-all-kinds-of-questions-2024-12", "glpat-" + random(10), "hf_" + random(20),
        "eyJhbGciOiJIUzI1NiJ9 is the first part", "ghs_" + random(20), "AC" + hex(32), "sk_test_" + random(24),
        // the token of every guide to JSON Web Tokens
        "eyJhbGciOiJIUzI1NiJ9." + "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIn0." + random(43),
        // names in code, links and packages
        "self.NavigationViewController.shared.configureCollectionViewLayout", "com.acme.NotificationServiceFactory.create.configurationPropertiesLoader",
        "https://fake.example/blog/pypi-publishing-with-trusted-publishers-from-github-actions-step-by-step", "xapp-thumbnailers-for-all-ebook-covers", "xapp-Thumbnailers-For-All-Ebook-Covers", "pypi-Publishing-With-Trusted-Publishers-From-GitHub-Actions-Step-By-Step",
        "glrt-runner-for-all-new-projects-in-2024", "SG.NavigationViewController.configureCollectionViewLayoutForAll", "xoxc-this-is-the-name-of-my-old-robot",
        // numbers that only look random
        "commit " + hex(40), "md5: " + hex(32), "sha256:" + hex(64), "id: 123e4567-e89b-12d3-a456-426614174000",
    ]

    @Test(arguments: noKeys)
    func otherValuesWithAShapeStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    // MARK: A random value behind a name

    @Test(arguments: [
        "api_key: @", "api key: @", "API-Key = @", "apiKey: '@'", "\"apiKey\": \"@\"", "WEATHER_API_KEY=@", "x-api-key: @", "my api key is @", "My API key is: @.", "api key @",
        "API key - @", "API Key\n@", "API key:\n@", "**API key:** `@`", "**API key**: @", "`API_KEY`: `@`", "__API key__: @", "API key (prod): @", "api_key => @", "let apiKey := @",
        "https://fake.example/v1?api_key=@&units=metric", "secret key: @", "SECRET_KEY = \"@\"", "secret_key_base: @", "access_token=@", "accessToken: \"@\"", "auth token: @", "authToken='@'",
        "refresh_token: @", "bot token: @", "session token: @", "client_secret: @", "clientSecret: '@'", "webhook secret: @", "jwt_secret=@", "jwt key: @", "bot secret: @", "token: @",
        "signing key: @", "service key: @", "account key: @", "master key: @", "encryption key: @", "deploy token: @", "personal token: @", "private token: @", "app secret: @", "consumer secret: @", "signing secret: @", "shared secret: @", "token secret: @",
        "API key for Weather: @", "API key for my new shop: @", "my API key for the project is @", "api key for my shop.com = @", "**API key for Weather**: @", "token de acceso para la tienda: @", "vercel --token @", "tool --secret=@", "{\"token\":\"@\"}", "my token is @", "secret: @",
        "VERCEL_TOKEN=@", "notion_token = @", "slackToken: '@'", "MAPS_KEY=@", "my-app-secret: @",
        "Authorization: Bearer @", "curl -H \"Authorization: Bearer @\" https://fake.example", "-H 'Authorization: token @'", "authorization: @", "Bearer @",
        "API key:\n\n@", "Here is your API key:\n\n```\n@\n```", "**Token:**\n```text\n@\n```", "API key:\r\n\r\n    @", "website token: @", "iPad token: @", "NEXT_AUTH_SECRET=@", "NEXT_PRIVATE_TOKEN=@",
        "mi clave api es @", "clave de la API: @", "token de acceso: @", "ключ API: @", "API-ключ: @", "токен: @", "мой токен это @", "API ключ для сайта: @", "секретный ключ: @", "секретного ключа: @", "token (new): @",
    ])
    func valueBehindAName(form: String) {
        for value in [Self.hex32, Self.random(32), "e7a1b2c4-93d5-4f60-8a7b-1c2d3e4f5a6b", "e7a1b2c4-93d5-4f60-8a7b-120984657731", "key-" + Self.hex(32), "Zx9-Qw3_Er5" + Self.random(24)] {
            let text = form.replacingOccurrences(of: "@", with: value)
            #expect(scan(text) == ["apiKey \(value)"], "\(text)")
        }
    }

    /// In a link only these names count, and not "token" alone.
    static let linkNames: [String] = [
        "api_key", "jwt_key", "bot_key", "secret_key", "access_key", "auth_key", "account_key", "signing_key", "encryption_key", "master_key", "service_key",
        "api_token", "jwt_token", "bot_token", "access_token", "auth_token", "bearer_token", "refresh_token", "session_token", "deploy_token", "personal_token",
        "private_token", "api_secret", "jwt_secret", "bot_secret", "client_secret", "app_secret", "consumer_secret", "webhook_secret", "signing_secret",
        "shared_secret", "token_secret",
    ]

    @Test(arguments: linkNames)
    func namesInALink(name: String) {
        #expect(scan("https://fake.example/x?a=1&\(name)=\(Self.random(28))") == ["apiKey \(Self.random(28))"])
    }

    /// A password stays a password: nothing of it is shown.
    @Test(arguments: ["clave secreta: @", "mi clave secreta es @", "contraseña del token: @", "contraseña de la api key: @", "password: @", "**contraseña del token:** @", "__Contraseña del token__: @", "**clave secreta:** `@`"])
    func passwordsStayPasswords(form: String) {
        for value in [Self.random(20), Self.hex32] {
            #expect(scan(form.replacingOccurrences(of: "@", with: value)) == ["password \(value)"], "\(form)")
        }
        #expect(scan("**contraseña del token:** \(Self.random(20))#22 ok") == ["password \(Self.random(20))#22"])
        #expect(scan("**password:** sk-\(Self.random(20))") == ["apiKey sk-\(Self.random(20))"], "as before")
    }

    /// A key with a clear shape ends where its shape ends, also behind a name.
    @Test func textNextToAKnownKey() {
        let value = Self.random(20), id = "AKIA" + "Q7X2M4K9P1R8S5T3", secret = Self.random(40), long = Self.random(36)
        #expect(scan("my api key is sk-proj-\(value).Please help") == ["apiKey sk-proj-\(value)"])
        #expect(scan("token=ghp_\(long).git") == ["apiKey ghp_\(long)"])
        #expect(scan("token: glpat-\(value).please") == ["apiKey glpat-\(value)"])
        #expect(scan("AWS access key: \(id)/\(secret)") == ["apiKey \(id)", "apiKey \(secret)"])
        #expect(scan("aws_secret_access_key=\(secret).Please") == ["apiKey \(secret)"])
        #expect(scan("AWS access key: \(id)/\(value)") == ["apiKey \(id)"])
        #expect(scan("secret key: \(value)/\(id)") == ["apiKey \(value)", "apiKey \(id)"])
        #expect(scan("secret key: ab1/\(id) token: \(value)") == ["apiKey \(id)", "apiKey \(value)"])
        #expect(scan("secret key: \(value.prefix(13))/\(id)") == ["apiKey \(id)"], "too short")
        #expect(scan("secret key: correct-horse-battery-staple/\(id)") == ["apiKey \(id)"], "words")
        #expect(scan("ghp_\(long) token: \(value) token: sk-\(value)") == ["apiKey ghp_\(long)", "apiKey \(value)", "apiKey sk-\(value)"])
        #expect(scan("Authorization: Bearer \(value)") == ["apiKey \(value)"])
        // 40 characters behind "secret key", but the value goes on: not from Amazon.
        #expect(scan("SECRET_KEY=\(secret)_\(value)") == ["apiKey \(secret)_\(value)"])
        #expect(scan("\(id),\(secret)-\(value)") == ["apiKey \(id)"])
    }

    /// The value of a Cloudflare tunnel starts like a JSON Web Token.
    @Test func otherLongValues() {
        let tunnel = "eyJhIjoi" + String(Self.random(70)) + "Key" + Self.random(70)
        #expect(scan("TUNNEL_TOKEN=\(tunnel)") == ["apiKey \(tunnel)"])
        // the longest name, and a long value
        let name = String(repeating: String(repeating: "A", count: 20) + "_", count: 5) + "TOKEN"
        #expect(scan("ok \(name)=\(Self.random(300))") == ["apiKey \(Self.random(300))"])
        #expect(scan("token: \(Self.random(30))Key\(Self.random(30))") == ["apiKey \(Self.random(30))Key\(Self.random(30))"])
    }

    /// Before "@fake-mail.com" it is the name of an email address.
    @Test func emailBehindAName() {
        let name = "a8f3k2j9x7q1m5z8w2"
        #expect(scan("token: \(name)@fake-mail.com") == ["email \(name)@fake-mail.com"])
        #expect(scan("api key: \(name).smith+1@fake-mail.co.uk") == ["email \(name).smith+1@fake-mail.co.uk"])
        #expect(scan("Bearer \(name)@fake-mail.com") == ["email \(name)@fake-mail.com"])
        // The kind is not checked: in a link this can also be seen as a password.
        #expect(scan("git clone https://x-access-token:\(name)@github.com/amy/a.git").map { $0.split(separator: " ").last } == [name[...]])
        #expect(scan("token: \(name)@prod") == ["apiKey \(name)"])
        #expect(scan("token: \(name)@10.0.0.12") == ["apiKey \(name)"])
        #expect(scan("see https://fake.example token: \(name)@fake-mail.com") == ["email \(name)@fake-mail.com"])
    }

    @Test func basicLogin() {
        #expect(scan("Authorization: Basic " + "YW15OlJpdmVyMjJ4WXo=") == ["apiKey YW15OlJpdmVyMjJ4WXo="])
    }

    @Test(arguments: [
        // words, names in code and instructions
        "api_key: YOUR_API_KEY_GOES_HERE_1", "api_key = os.environ[\"OPENAI_API_KEY_2\"]", "apiKey: process.env.API_KEY_V2", "api_key=my_api_key_from_config_v2", "apiKey: apiKeyV2Production",
        "token: getAccessTokenSilently2()", "token = response.data.accessToken2", "token: useState1AndUseEffect2()", "secret: correctHorseBattery9", "The secret is to use fresh2024tomatoes",
        "api key: see section 12 of the manual", "access token expires in 3600 seconds", "the token is refreshed every 15 minutes", "API token limit is 128000", "max_tokens: 4096",
        "Authorization: Bearer <token>", "Authorization: Bearer YOUR_ACCESS_TOKEN_1234", "Bearer $TOKEN", "bearer of good news2024today", "api_key: \"\"", "token: 2024-12-31T14:12:58.123Z",
        "token: gpt-4o-mini-2024-07-18", "secret santa 2024-12-24", "api key - https://fake.example/docs/api2/keys3", "api_key: 1234567890abcdef12", "token: aaaaaaaaaaaaaaaa1111", "session token: abc123",
        "api_key: 1a2b3c4d5e6f7a8b9c0d", "api_key=example-@", "token: YOUR-@", "api key: a2b4c-d3e5f-g6h7i", "token_@", "secret@", "my-api-key-@", "token: iOSAppOnAMacOrPC",
        // other names
        "client_id: @", "api_key_id: @", "next_page_token: @", "nextPageToken: '@'", "csrf_token=@", "csrfToken: '@'", "X_CSRF_TOKEN=@", "NEXT_PUBLIC_MAP_KEY=@", "STRIPE_PUBLISHABLE_KEY=@", "device_token: @",
        "primary_key=@", "token count: @", "tokens: @", "https://fake.example/verify?token=@", "https://fake.example/x?a=1&token=@",
        "NEXT_PUBLIC_API_KEY=@", "NEXT_PUBLIC_AUTH_TOKEN=@", "public api key: @", "publishable-api-key: @", "nextToken=@", "next_token: @", "paginationToken: @", "pagination_token=@", "skipToken: '@'", "next token: @",
        "clientToken: @", "client token: @", "IDEMPOTENCY_KEY=@", "CACHE_KEY=user_@", "api_key: 123e4567-e89b-12d3-a456-426614174000", "See the API key page.\n\n@", "API key\n\n@",
        "csrf token: @", "CSRF Token: @", "next page token: @", "device token = @", "public token: @", "hash_token: @", "public key token: b77a5c561934e089",
        "Culture=neutral, PublicKeyToken=b77a5c561934e089",
        "NEXT_PUBLIC_WEATHER_API_KEY=@", "NEXT_PUBLIC_FIREBASE_AUTH_TOKEN=@", "NEXT_PUBLIC_MAPBOX_ACCESS_TOKEN=@", "VITE_PUBLIC_MAPS_API_KEY=@", "publicApiKey: '@'", "nextPublicApiKey: '@'", "PublicApiKey: @", "publishable_test_api_key: @",
        "publishableApiKey: @", "myPublishableApiKey: @", "STRIPE_PUBLISHABLE_API_KEY=@", "Publishable-Api-Key: @", "publishable api key: @", "API key (public): @",
        "SORT_KEY=@", "PARTITION_KEY=@", "FOREIGN_KEY=@", "S3_OBJECT_KEY=@/a.png", "api key for the project @", "token for commit @", "--no-token @",
        // each of these words in a name, and right before "token"
        "next-token: @", "pagination token: @", "skip token: @", "skip_token=@", "client_token=@", "clientToken=@",
        // samples from guides
        "Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...", "Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9", "token: \"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9…\"",
        "Authorization: Basic dXNlcjpwYXNzd29yZA==", "Authorization: Basic dXNlcm5hbWU6cGFzc3dvcmQ=", "Authorization: Basic YWxhZGRpbjpvcGVuc2VzYW1l",
        "bot token: 123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11", "telegram bot token 110201543:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw",
        // code and settings
        "token: ${{ secrets.GITHUB_TOKEN2 }}", "secretName: my-secret-name-v2-prod", "secret arn:aws:secretsmanager:us-east-1:123456789012:secret:prod/db-AbC123", "SSH key: SHA256:@",
        "authorization: AWS4-HMAC-SHA256 Credential=x", "kubeadm join --token abcdef.0123456789abcdef 10.0.0.1:6443", "aws_secret_access_key: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
        // not secret
        "api_key: pk_live_@", "api_key=sk_test_@", "token: 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D",
    ])
    func otherTextStaysQuiet(form: String) {
        #expect(scan(form.replacingOccurrences(of: "@", with: Self.random(28))) == [])
    }

    static let notSecret = ["hash", "csrf", "xsrf", "page", "continuation", "sync", "cursor", "cancel", "pad", "eos", "bos", "unk", "upload", "device", "push", "fcm", "apns", "registration", "public", "publishable", "site", "cache", "idempotency"]

    @Test(arguments: notSecret)
    func namesThatAreNotSecret(word: String) {
        for form in ["\(word)_token: @", "\(word) token: @", "\(word)Token: @", "my_\(word)_id_token=@", "\(word.uppercased())_KEY=@"] {
            #expect(scan(form.replacingOccurrences(of: "@", with: Self.random(28))) == [], "\(form)")
        }
    }

    @Test(arguments: ["hbGciOi", "0eXAiOi", "raWQiOi", "4NXQiOi"])
    func firstPartOfAJSONWebToken(start: String) {
        #expect(scan("Authorization: Bearer eyJ\(start)\(Self.random(20))") == [])
        #expect(scan("Authorization: Bearer eyJx\(start)\(Self.random(20))") == ["apiKey eyJx\(start)\(Self.random(20))"])
    }

    /// Only the parts of a text around long values are searched. A key must be
    /// found wherever it is, and also when there are many long values.
    @Test func longTexts() {
        let key = Self.random(32), words = String(repeating: "one two. ", count: 400), link = "https://fake.example/a/long/link/without/a/key "
        #expect(scan(words + "api_key: \(key) " + words) == ["apiKey \(key)"])
        #expect(scan("😀 ключ " + words + "\nключ API: \(key)") == ["apiKey \(key)"])
        #expect(scan(String(repeating: link, count: 30) + "token=\(key)\n" + String(repeating: link, count: 30)) == ["apiKey \(key)"])
        #expect(scan("api_key: \(key)\n" + words + "\nglpat-\(Self.random(20))") == ["apiKey \(key)", "apiKey glpat-\(Self.random(20))"])
        #expect(APIKeyDetector.partsWithLongValues(of: words) == [])
    }

    // MARK: Masks, titles and speed

    /// Only a prefix that everybody knows is shown, and the last 4 characters.
    static let masks: [(String, String)] = [
        ("glpat-\(random(20))", "glp..."), ("SG.\(random(22)).\(random(43))", "SG...."), ("sk-\(random(28))", "sk-..."), ("AKIA\("Q7X2M4K9P1R8S5T3")", "AKI..."),
        ("r8_\(random(37))", "r8_..."), ("sq0atp-\(random(22))", "sq0..."), ("pat\(random(14)).\(hex(64))", "pat..."), ("dapi\(hex(32))", "dap..."), ("ghp_\(random(36))", "ghp..."),
        ("key-\(hex(32))", "key..."), ("xoxe.xoxp-1-\(random(60))", "xox..."), ("github_pat_\(random(40))", "git..."), ("sk_live_\(random(24))", "sk_..."),
        ("kQ-8mZ2q7Wm2\(random(20))", "****"), ("Zx9-Qw3_Er5\(random(24))", "****"), ("pat\(random(30))", "****"), ("my_\(random(24))", "****"),
        ("sb_secret_\(random(22))", "sb_..."), (hex(32), "****"), (random(32), "****"), ("e7a1b2c4-93d5-4f60-8a7b-1c2d3e4f5a6b", "****"),
    ]

    @Test(arguments: masks)
    func mask(key: String, start: String) {
        #expect(Masker.mask(key, kind: .apiKey) == start + key.suffix(4))
    }

    @Test func titlesAndAnswers() throws {
        let key = Self.hex32
        #expect(Masker.maskTitle("api key \(key) fails", detectors: []) == "api key ****e69c fails")
        let chat = Conversation(id: "c", title: "\(key) fails", createdAt: nil, updatedAt: nil, messages: [
            Message(id: "u", role: .user, text: "WEATHER_API_KEY=\(key)", createdAt: nil), Message(id: "a", role: .assistant, text: "Call it with \(key).", createdAt: nil),
        ])
        let report = ScanReport(conversations: [chat], findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]))
        #expect(report.findings.first?.conversationTitle == "****e69c fails")
        #expect(report.findings.allSatisfy { $0.kind == .apiKey })
    }

    /// 8x more text should take about 8x longer; quadratic code would take 64x.
    /// "@" is a long value: only the text around one is searched.
    @Test(arguments: [
        "api_key@", "api-key-@", "api_key=a1", "token @ ", "token token token token @ ", "token-", "A_", "a_token", "AB_KEY=", "AB_KEY=@ ", "Bearer @ ", "ghs_aaaaaaaaaa.", "eyJaaaaaaaaaa.", "SG.", "secret key @ ", "1234567:", "bot123456:a",
        "xoxe.", "AKIAQ7X2M4K9P1R8S5T3,", "token: AKIAQ7X2M4K9P1R8S5T3/@ ", "authorization: @ ", "a1B2c3D4", "slackToken:@ ", "токен @ ", "clave de la api @ ", "api key for a b c @ ", "https://hooks.slack.com/services/T0AB12CD3/", "x_public_@ api_key=@ ",
    ])
    func manyPartsScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let piece = piece.replacingOccurrences(of: "@", with: Self.random(20))
            let text = String(repeating: piece, count: bytes / piece.utf8.count) + "("
            #expect(APIKeyDetector.partsWithLongValues(of: text).reduce(0) { $0 + $1.length } > bytes / 2, "the rules read this text")
            return (0..<3).map { _ in
                let start = Date()
                _ = APIKeyDetector().detect(in: text) + NamedAPIKeyDetector().detect(in: text)
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let small = max(bestTime(10_000), 0.005)
        let large = bestTime(80_000)
        #expect(large < small * 25, "10 KB: \(small) s, 80 KB: \(large) s")
    }
}
