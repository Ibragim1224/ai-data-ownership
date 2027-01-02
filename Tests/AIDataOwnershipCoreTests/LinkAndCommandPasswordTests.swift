import Foundation
import Testing
@testable import AIDataOwnershipCore

// Passwords in links and commands: "postgres://admin:River#22@db/app",
// "mysql -u root -pRiver22x". All values are fake.

@Suite("Passwords in links and commands")
struct LinkAndCommandPasswordTests {
    private func scan(_ text: String, answer: String? = nil) -> [String] {
        var messages = [Message(id: "u", role: .user, text: text, createdAt: nil)]
        if let answer { messages.append(Message(id: "a", role: .assistant, text: answer, createdAt: nil)) }
        let chat = Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: messages)
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map { "\($0.kind.rawValue) \(text[$0.range])" }
    }

    // MARK: Links

    @Test(arguments: [
        "postgres://admin:River22x@db.fake.example:5432/app", "postgresql://admin:River22x@localhost/app", "mysql://root:River22x@10.0.0.5:3306/shop",
        "mongodb+srv://amy:River22x@cluster0.fake.mongodb.net/test", "mongodb://amy:River22x@h1:27017,h2:27017/db", "redis://:River22x@localhost:6379/0",
        "amqp://amy:River22x@mq.fake.example", "https://amy:River22x@fake.example/repo.git", "git clone https://amy:River22x@fake.example/a.git",
        "ftp://amy:River22x@ftp.fake.example", "ftp://amy@fake-mail.com:River22x@ftp.fake.example", "smb://amy:River22x@nas/share",
        "DATABASE_URL=postgres://admin:River22x@db/app", "DATABASE_URL=\"postgres://admin:River22x@db/app\"", "see `redis://:River22x@h:1/0`, please",
        "jdbc:postgresql://amy:River22x@db/app", "postgres://admin:River22x@<host>/db", "postgres://<user>:River22x@db.fake.example/app", "mongodb+srv://<username>:River22x@cluster0.fake.mongodb.net/test", "postgres://admin:River22x@[::1]:5432/db",
        "https://amy:River22x@fake.example/x?mail=bob", "https://amy:River22x@fake.example?x=1",
    ])
    func passwordInALink(text: String) {
        #expect(scan(text) == ["password River22x"])
    }

    @Test(arguments: [
        ("postgres://admin:River%2322@db/app", ["password River%2322"]), ("postgres://admin:P@ss#22x@localhost/app", ["password P@ss#22x"]),
        ("postgres://admin:Rivers@22x@localhost/app", ["password Rivers@22x"]), ("amqp://amy:sunshine@mq", ["password sunshine"]),
        ("mysql://admin:482913@db/app", ["password 482913"]), ("mysql://admin:2024!Rock@db/app", ["password 2024!Rock"]),
        ("mysql://amy:2024.River@db/app", ["password 2024.River"]), ("mysql://amy:River2@db/app", ["password River2"]), ("mysql://amy:River@db/app", []),
        ("{\"url\":\"redis://:River22x@localhost\",\"to\":\"amy@fake-mail.com\"}", ["password River22x", "email amy@fake-mail.com"]),
        // Two links, and a link after a password.
        ("mysql://a:River22x@db/x redis://:Blue!44@h/0", ["password River22x", "password Blue!44"]),
        ("password: River22x, amqp://amy:Blue!44@mq", ["password River22x", "password Blue!44"]),
        // The address behind a short password is still an email address.
        ("https://amy:abc@fake.example/x?mail=bob@fake-mail.com", ["email bob@fake-mail.com"]),
    ])
    func otherLinks(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    @Test(arguments: [
        "postgres://user:password@localhost/db", "postgres://user:pass@host/db", "https://user:secret@fake.example", "mongodb://<user>:<password>@host",
        "postgres://postgres:postgres@localhost", "postgres://postgres:[YOUR-PASSWORD]@db.fake.example:5432/postgres", "mysql://${DB_USER}:${DB_PASS}@host/db",
        "postgresql://%s:%s@%s/%s", "https://$USER:$TOKEN@fake.example/a.git", "https://amy:%TOKEN%@fake.example", "mysql://amy:$PG_LOGIN2@db/x", "mysql://amy:${PG_LOGIN2}@db/x", "mysql://amy:......@db/x", "mysql://root:mysecretpassword@db/x",
        "mysql://root:your_password@db/x", "https://x:x-oauth-basic@fake.example", "https://client_id:client_secret@fake.example", "redis://:******@h/0",
        "https://amy:{{ token }}@fake.example", "ftp://amy:пароль@fake.example", "ftp://amy:passwort@fake.example", "ftp://amy:contrasena@fake.example",
        "ftp://amy:mot_de_passe@fake.example", "ftp://amy:senha@fake.example", "postgres://user:YOUR_PASSWORD_HERE@host/db", "postgres://user:password-goes-here@host/db", "mongodb://root:example@mongo:27017", "postgres://admin:changeme@db",
        // a port, a path, a version
        "https://fake.example:8080/a@b", "https://fake.example:8443/path/@amy", "http://localhost:3000/@vite/client", "http://localhost:3000?a@b",
        "[http://localhost:3000](mailto:amy@b)", "http://localhost:3000,amy@b", "docker://alpine:3.19.1@sha256:0a1b2c3d", "ssh://git@fake.example:2222/a.git",
        "git@fake.example:amy/repo.git", "https://fake.example/a:b2c3d4@x",
    ])
    func otherLinksStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    // MARK: Parts of a link

    @Test(arguments: [
        ("https://fake.example/login?user=amy&password=River22x&next=1", ["password River22x"]),
        ("https://fake.example/login?password=River22x&amp;next=1", ["password River22x"]),
        ("https://fake.example/login?db_password=River22x&next=1", ["password River22x"]),
        ("https://fake.example/login?password=River22x&passcode=Blue!44", ["password River22x", "password Blue!44"]),
        ("jdbc:sqlserver://db;user=sa;password=River22x;encrypt=true", ["password River22x"]),
        ("Server=db;User Id=amy;Password=River22x;Encrypt=True;", ["password River22x"]),
        ("Server=db; Password=River22x; Encrypt=True;", ["password River22x"]), ("Server=db;Password=River22x;User ID=sa", ["password River22x"]),
        ("Server=db;Password=River22x;Integrated Security = no", ["password River22x"]), ("Server=db;Password=River22x ;User ID=sa", ["password River22x"]),
        // In a list only ";" ends a value, and in a link only "&".
        ("Server=db;Password=River22x&b=2;Encrypt=True", ["password River22x&b=2"]), ("https://fake.example/?password=River22x;a=1&next=1", ["password River22x;a=1"]),
        // No list of parts: "&" and ";" belong to the password.
        ("password=River&Rock=22", ["password River&Rock=22"]), ("password: River;Rock=22", ["password River;Rock=22"]),
        ("https://fake.example/?password=River&22x", ["password River&22x"]), ("a;password=River&Rock=22", ["password River&Rock=22"]),
        ("x;password=\"River;Rock=22\"", ["password River;Rock=22"]), ("Hello; password: River#22;Rock=22", ["password River#22;Rock=22"]),
        ("ok & password is River#22&Rock=22", ["password River#22&Rock=22"]),
        ("ok & password=River#22&Rock=22", ["password River#22&Rock=22"]), ("ok; password=River;Rock=22", ["password River;Rock=22"]),
        // An empty or a short value: the next part is not a password.
        ("https://fake.example/login?password=&next=1", []), ("https://fake.example/login?password=reset&next=1", []), ("Server=db;Password=;Encrypt=True;", []),
    ])
    func aPasswordEndsBeforeTheNextPart(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    // MARK: Commands

    @Test(arguments: [
        "mysql -u root -pRiver22x shop", "mysql -u root -p River22x", "mysql -uroot -p'River22x' shop", "mysqldump -h db -P 3306 -u root -pRiver22x shop > a.sql",
        "mysql -uroot -pRiver22x<a.sql", "mysql -u root -pRiver22x; ls", "mariadb -u root -p\"River22x\"", "/usr/bin/mysql -pRiver22x", "mysql.exe -u root -pRiver22x",
        "PGPASSWORD=River22x psql -h db", "PGPASSWORD='River22x' pg_dump", "export SSHPASS=River22x", "PGPASSWORD: River22x", "REDISCLI_AUTH=River22x redis-cli",
        "curl -u amy:River22x https://fake.example", "curl --user amy:River22x https://fake.example", "curl -sSu amy:River22x https://fake.example",
        "curl -uamy:River22x https://fake.example", "curl -u \"amy:River22x\" https://fake.example", "curl -u 'amy:River22x' https://fake.example",
        "curl -X POST \\\n  -u amy:River22x \\\n  https://fake.example", "curl https://fake.example --proxy-user amy:River22x", "`curl -u amy:River22x`",
        "sshpass -p River22x ssh amy@host", "sshpass -p 'River22x' ssh amy@host", "sshpass -pRiver22x ssh amy@host",
        "docker login -u amy -p River22x", "docker login -u amy -p River22x reg.fake.example", "docker login \\\n  -u amy \\\r\n  -p \"River22x\"", "podman login -p=River22x",
        "mongosh -u amy -p River22x", "mongodump --port 27017 -u amy -pRiver22x", "redis-cli -h db -p 6379 -a River22x ping", "redis-cli --pass River22x",
        "sqlcmd -S db -U sa -P River22x -Q x", "echo River22x | sudo -S ls", "echo 'River22x' | sudo -S ls", "echo \"River22x\" | sudo -kS ls", "echo -n River22x|sudo -S ls",
        "echo River22x | docker login -u amy --password-stdin", "net use Z: \\\\nas\\share River22x /user:amy", "net use \\\\nas\\share /user:amy River22x",
        "NET USER amy River22x /ADD", "htpasswd -b .htpasswd amy River22x", "htpasswd -nb amy River22x", "htpasswd -c -b -C 10 .htpasswd amy River22x",
        "htpasswd -bc /etc/web/.htpasswd amy River22x\nok", "htpasswd -b file amy 'River22x' please", "net user amy \"River22x\" /add",
        // ";", "&" and "|" in quotes don't end the command
        "curl -H \"Accept: application/json; charset=utf-8\" -u amy:River22x https://fake.example", "curl \"https://fake.example/a?x=1&y=2\" -u amy:River22x",
        "mysql -h db -e \"use shop; show tables;\" -pRiver22x", "mysql -h db -e 'a|b' -pRiver22x", "it's mysql -h db -pRiver22x",
        // "'" in a sentence opens no quotes, but right behind an option it does
        "mysql doesn't accept -pRiver22x and I don't know why", "mysql won't connect when I use -pRiver22x, what's wrong?", "curl won't let me use -u amy:River22x, why's that?",
        "mysql -h db -e'a;b' -pRiver22x", "mysql -h db -Ne'show tables;' -pRiver22x", "curl -sH'Accept: text/html; charset=utf-8' -u amy:River22x https://fake.example", "mysql 8.0's login -pRiver22x isn't working",
        "curl isn't happy: -u amy:River22x", "curl https://fake.example/fs/mkdir -u amy:River22x", "curl https://fake.example/mkdir -u amy:River22x",
        "{\"PGPASSWORD\": \"River22x\"}", "env = {'PGPASSWORD': 'River22x'}", "os.environ[\"PGPASSWORD\"] = \"River22x\"", "{ PGPASSWORD: 'River22x' }", "PGPASSWORD=River22x, then psql",
        "**mysql -u root -pRiver22x**", "run **sshpass -p River22x**", "***mysql -pRiver22x***", "mysql -u root -pRiver22x&& ls",
    ])
    func passwordInACommand(text: String) {
        #expect(scan(text) == ["password River22x"])
    }

    @Test(arguments: [
        ("curl -u amy:sunshine https://fake.example", ["password sunshine"]), ("curl -u 'amy:$ecret22' https://fake.example", ["password $ecret22"]),
        ("curl -u \"amy:River Rock 22\" https://fake.example", ["password River Rock 22"]), ("mysql -p'$ecretly' shop", ["password $ecretly"]),
        ("net user amy 'River Rock 22' /add", ["password River Rock 22"]), ("net use \\\\nas\\share \"River Rock 22\" /user:amy", ["password River Rock 22"]),
        ("mysql -u root -p482913 shop", ["password 482913"]), ("PGPASSWORD=River22x! psql", ["password River22x!"]), ("sshpass -p 'River#22' ssh a", ["password River#22"]), ("sshpass -p RiverSide ssh a", ["password RiverSide"]),
        ("mysql -pRiver22x a && curl -u amy:Blue!44 https://x", ["password River22x", "password Blue!44"]),
        ("mysql -pRiver22x -h db\nmysql -pBlue!44 -h db", ["password River22x", "password Blue!44"]),
        ("mysql -u root --password=River22x shop", ["password River22x"]), ("mysql -u root -password=River22x shop", ["password River22x"]), ("mysql -u root -p river#22", ["password river#22"]), ("mysql -pRiver22** shop", ["password River22**"]),
        ("mysql -pRiver&22x shop", ["password River&22x"]), ("mysql -h \"db; -pRiver22x shop", []),
    ])
    func otherCommands(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    @Test(arguments: [
        "ssh -p 2222 amy@host", "mkdir -p folder/sub2", "cp -pR a1 b2", "docker run -p 8080:80 nginx", "docker run -p 127.0.0.1:8080:80 nginx",
        "mysql -u root -p", "mysql -u root -p shop", "mysql -u root -p shop_2024", "mysql -u root -p app-db1 < a.sql", "mysql -u root -p -h db1.fake.example",
        "Use mysql -previously it worked", "mysql -u root; grep -pRiver22x", "mysql -u root -p\ngrep -pRiver22x",
        "docker login fails with the -p option", "docker login -p $PASS", "docker login -p \"$DOCKER_PASS2\"", "docker login -p ${PASS2}", "docker login -p $(cat pass2.txt)",
        "docker login -p <password>", "docker login -p your_password", "sshpass -p \"$SSH_PASS2\" ssh a@b", "sshpass -e ssh a@b", "sshpass -p %PASS2% ssh a",
        "mongosh --port 27017 -p", "mongosh -u amy -p --host=db1", "mongosh -port 270171", "redis-cli -h db -p 637900", "redis-cli -a -h db1.fake",
        "curl -u username:password https://x", "curl -u amy:$TOKEN https://x", "curl -u \"$USER:$PASS\" https://x", "curl -u client_id:client_secret https://x",
        "curl -u <user>:<token> https://x", "curl -u admin:Admin https://x", "curl -u postgres:Postgres https://x", "curl -A Mozilla:River22x https://x", "curl --user-agent amy:River22x https://x",
        "echo hello2 | sudo tee /etc/x1", "echo $PASS2 | sudo -S ls", "echo River22x | grep -S x", "echo River22x; sudo -S ls",
        "net use \\\\nas\\share documents2", "net use Z: /delete2", "net user amy * /add", "net user amy /active:yes2", "htpasswd -c .htpasswd2 amy2",
        "htpasswd -b file2 amy2", "SSHPASS=$PASS2", "PGPASSWORD= psql -h db1", "PGPASSWORD=password", "docker run --name mysql -p 3306:3306 -d mysql:8", "docker run --name mysql -p3306:3306 mysql",
        "docker run --name mongo -p 127.0.0.1:27017:27017 mongo", "docker run --name mongo -p 27017:27017/tcp mongo", "mysql ports: nmap -p 3306,33060 db1", "mysql ports: nmap -p 3306-3310 db1", "for mysql: mkdir -p /var/lib/data2",
        "with mysql use mkdir -p ./data/db1", "with mysql use mkdir -p ~/data/db1", "mysql guide, step -p https://fake.example/a1", "mysql: md -p C:\\data\\db1",
        "MYPGPASSWORD=$X; MYPGPASSWORDS are River22x", "MYSSHPASS=River22x", "sudo MYSSHPASS=River22x", "sudo x.SSHPASS=River22x", "curl isn't the tool; that's for ssh: -u amy:River22x",
        "with mysql use /bin/mkdir -p Backups/daily2", "RUN echo mysql (mkdir -p Backups/daily2)",
        // code, variables, files and folders
        "env: { PGPASSWORD: process.env.DB_SECRET }", "PGPASSWORD: process.env.DB_SECRET,", "const env = { PGPASSWORD: process.env.DB_SECRET};", "PGPASSWORD: config.db.secret,", "f({ PGPASSWORD: config.db.secret2 });", "PGPASSWORD: process.env.DB_PASSWORD!,", "f({PGPASSWORD: config.db.secret2})", "f(PGPASSWORD=config.db.secret2)", "[PGPASSWORD=config.db.secret]", "{PGPASSWORD: config.db.secret}",
        "{\"PGPASSWORD\": db_secret}", "env['PGPASSWORD'] = settings_db2", "PGPASSWORD=os.getenv(\"DB_PW\") psql", "docker login -u amy -p $env:DOCKER_TOKEN", "docker login -u amy -p \"$Env:DOCKER_TOKEN\"",
        "docker run --name mysql -p $MYSQL_PORT:3306 -d mysql:8", "docker run --name mysql -p $MYSQL_PORT:3306/tcp mysql", "mysql -u root -p $HOME/data2",
        "docker exec mysql mkdir -p backups/daily2", "docker exec mysql mkdir -m 755 -p Backups/daily2", "mysql -u root -p <Dump2.sql", "mysql -u root -p >Dump2.sql", "mysql -u root -p;ls2222",
        "mysql -u root -p WordPress", "mysql -u root -p&&ls2222", "mysql -u root -password1 shop",
        "with mysql use cp -p ./data/db1 b", "with mysql use cp -p ~/data/db1 b", "with mysql use cp -p /var/lib/data2 b",
    ])
    func otherCommandsStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    /// Every part has a limit, so a long text stays fast.
    @Test func limits() {
        let long = String(repeating: "River22x", count: 40)
        #expect(scan("ftp://amy:\(long.prefix(200))@db/app") == ["password \(long.prefix(200))"])
        #expect(scan("ftp://amy:\(long.prefix(201))@db/app") == [])
        // 300 characters between the command and its option (" -h " and 296 more)
        #expect(scan("mysql -h \(String(repeating: "a", count: 296)) -pRiver22x") == ["password River22x"])
        #expect(scan("mysql -h \(String(repeating: "a", count: 297)) -pRiver22x") == [])
        // 300 characters to find the next part ("&next=" has 6)
        #expect(scan("https://fake.example/?password=\(long.prefix(294))&next=1") == ["password \(long.prefix(294))"])
        #expect(scan("https://fake.example/?password=\(long.prefix(295))&next=1") == ["password \(long.prefix(295))&next=1"])
    }

    // MARK: Titles, answers and speed

    /// Main reports the value with everything behind it. Only the names and the
    /// ordinary parts may be left out, never a password.
    static let listsWithSecrets: [(String, [String])] = [
        ("Server=db;Database=shop;Uid=sa;Pwd=sunshine;Encrypt=True", ["sunshine"]),
        ("DRIVER={ODBC Driver 17 for SQL Server};SERVER=db;UID=sa;PWD=dragonfly;Encrypt=yes", ["dragonfly"]),
        ("https://fake.example/login?user=amy&pass=sunshine&submit=1", ["sunshine"]),
        ("https://fake.example/login?user=amy&pw=butterfly&next=home", ["butterfly"]),
        ("https://fake.example/login?password=River22x&newPassword=Blue!44", ["River22x", "Blue!44"]),
        ("https://fake.example/reset?password=River22x&password2=Blue!44zz", ["River22x", "Blue!44zz"]),
        ("https://fake.example/reset?password=River22x&password_confirmation=sunshine", ["River22x", "sunshine"]),
        ("Server=db;Password=River22x;SslPassword=Blue!44zz", ["River22x", "Blue!44zz"]),
        ("https://fake.example/login?user=amy&amp;password=River22x&amp;newPassword=Blue!44", ["River22x", "Blue!44"]),
        ("Server = db; Uid = sa; Pwd = sunshine;Encrypt=True", ["sunshine"]),
        // The first value is too short or no password, the next one counts.
        ("https://fake.example/login?password=reset&newPassword=Blue!44", ["Blue!44"]),
        ("Server=db;Password=getpass();SslPassword=Blue!44zz", ["Blue!44zz"]),
        ("grant_type=password&username=amy&password=River22x&client_secret=Tiger2024fake&token_type=bearer", ["River22x", "Tiger2024fake"]),
        ("Server=db;Password=River22x;User ID=amy;SslPassword=Blue!44zz please", ["River22x", "Blue!44zz"]),
        // As on main, where the whole text is no code.
        ("Server=db;Password=data.River;Encrypt=True", ["data.River"]),
        // Two password words before the first value.
        ("Server=db; password pw = River22x;SslPassword=Blue!44", ["River22x", "Blue!44"]),
        ("Server=db;password passcode=River22x;SslPassword=Blue!44", ["River22x", "Blue!44"]),
        // The last value goes on behind the 300 characters that are read.
        ("https://fake.example/?password=River22x&next=\(String(repeating: "a", count: 270))&client_secret=Blue!44Tiger!99Kot#55Fake", ["River22x", "Blue!44Tiger!99Kot#55Fake"]),
        ("https://fake.example/?password=River22x&next=\(String(repeating: "a", count: 270))&client_secret=Blue!44Tiger!99Kot#55Fake&page=2", ["River22x", "Blue!44Tiger!99Kot#55Fake"]),
        ("Server=db;Password=River22x;Name=\(String(repeating: "a", count: 270));SslPassword=Blue!44Tiger!99Kot#55Fake;Encrypt=True", ["River22x", "Blue!44Tiger!99Kot#55Fake"]),
        // A PIN is short. Other short values are not reported.
        ("https://fake.example/login?password=River22x&pin=4829", ["River22x", "4829"]),
        ("https://fake.example/login?password=River22x&next=1&userPin=48291&client_secret=Blue!44", ["River22x", "48291", "Blue!44"]),
        ("https://fake.example/login?password=getpass()&cvv=123&password2=Blue!44", ["123", "Blue!44"]),
        ("Server=db;Password=River22x;otp=4829;Pwd = Blue!44", ["River22x", "4829", "Blue!44"]),
        ("https://fake.example/login?password=River22x&pin=48&otp=&pin2=abcd&spin=4829&key=4829&token=ab1", ["River22x"]),
        // Nothing before the name.
        ("password=River22x&next=1", ["River22x&next=1"]), ("pwd=River22x;Encrypt=True", ["River22x;Encrypt=True"]),
    ]

    @Test(arguments: listsWithSecrets)
    func noSecretIsLostBehindTheCut(text: String, expected: [String]) {
        #expect(scan(text) == expected.map { "password " + $0 })
    }

    @Test func namesOfLaterSecrets() {
        for name in ["newPass", "newPassword", "oldPasswd", "myPasscode", "keyPassphrase", "newPwd", "myPw", "SslPassword", "clientSecret", "resetToken", "accountKey",
                     "password2", "newPass_12", "myPasswordConfirm", "my_password_confirmation", "newPasswordRepeat", "newPasswordAgain", "myPasswordNew", "myPassword.old",
                     "password_verify", "newPasswordVerification", "password_check", "pin", "user_pin", "userPin", "cardPIN", "otp", "smsOtp", "smsOTP", "cvv", "cvc", "sig", "signature", "urlSignature", "secret_answer", "secretAnswer", "security_answer", "contrasena", "clave", "senha", "primaryKey", "primary_key", "recorder_key", "reorderKey"] {
            #expect(scan("https://fake.example/reset?password=River22x&\(name)=Blue!44zz&page=2") == ["password River22x", "password Blue!44zz"], "\(name)")
            #expect(scan("Server=db;Password=River22x;\(name)=Blue!44zz;Encrypt=True") == ["password River22x", "password Blue!44zz"], "\(name)")
        }
        for name in ["token_type", "keyword", "passport", "tokenTypes", "user", "passwordLength", "shipping", "spin", "SPIN", "SHIPPIN", "design", "sigma", "unsig", "answer", "answers",
                     "sort_key", "sortKey", "sort-key", "sort.key", "order_key", "group_key", "partition_key", "foreign_key", "object_key", "cacheKey", "publicKey"] {
            #expect(scan("https://fake.example/reset?password=River22x&\(name)=holiday&page=2") == ["password River22x"], "\(name)")
        }
    }

    /// A link or list in code ends at the quote, the ")" or the tag behind it. What
    /// comes next is found on its own.
    @Test func linksInCode() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        let link = "https://fake.example/login?password=River22x&"
        for (name, value) in [("pin", "4829"), ("sig", "Blue!44zz"), ("client_secret", "Blue!44zz")] {
            let first = ["password River22x", "password \(value)"]
            #expect(scan("{\"url\":\"\(link)\(name)=\(value)\",\"token\":\"\(key)\"}") == first + ["apiKey \(key)"])
            #expect(scan("{\"url\":\"\(link)\(name)=\(value)\",\"email\":\"amy@fake-mail.com\"}") == first + ["email amy@fake-mail.com"])
            #expect(scan("{'url':'\(link)\(name)=\(value)','card':'4111111111111111'}") == first + ["creditCard 4111111111111111"])
            #expect(scan("<a href=\"\(link)\(name)=\(value)\">amy@fake-mail.com</a>") == first + ["email amy@fake-mail.com"])
            #expect(scan("<td>\(link)\(name)=\(value)</td><td>amy@fake-mail.com</td>") == first + ["email amy@fake-mail.com"])
            #expect(scan("requests.get(\"\(link)\(name)=\(value)\",headers={\"api_key\":\"\(key)\"})") == first + ["apiKey \(key)"])
            #expect(scan("\"Server=db;Password=River22x;\(name)=\(value)\",\"email\":\"amy@fake-mail.com\"") == first + ["email amy@fake-mail.com"])
            #expect(scan("[x](\(link)\(name)=\(value)),\(key)x") == first)
            for end in ["\"", "'", "`", ")", ".", ",", ").", "\")"] {
                #expect(scan("(\"'`\(link)\(name)=\(value)\(end)") == first, "\(name) \(end)")
            }
        }
        // The first value too, when another link stands in the same text.
        #expect(scan("{\"a\":\"https://a.example/?password=River22x\",\"b\":\"https://b.example/?x=1&y=2\"}") == ["password River22x"])
        // A quote or "<" in a password, and a quote that was not opened before the name.
        for value in ["Blue'44zz", "Blue\"44zz", "Blue)44zz", "Blue<44zz", "Blue',44zz", "Blue),44zz"] {
            #expect(scan("\(link)client_secret=\(value)") == ["password River22x", "password \(value)"], "\(value)")
        }
        #expect(scan("{\"url\":\"\(link)client_secret=Blue'44\"zz\"}") == ["password River22x", "password Blue'44\"zz"])
    }

    /// Other things that can follow the quote, and other marks around a link.
    @Test func moreLinksInCode() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        let link = "https://fake.example/login?password=River22x&"
        for (name, value) in [("otp", "4829"), ("pin", "482913"), ("client_secret", "Blue!44zz")] {
            let first = ["password River22x", "password \(value)"], email = first + ["email amy@fake-mail.com"]
            #expect(scan("requests.get(\"\(link)\(name)=\(value)\".format(token=\"\(key)\"))") == first + ["apiKey \(key)"], "\(name)")
            #expect(scan("url=\"\(link)\(name)=\(value)\"+token=\"\(key)\"") == first + ["apiKey \(key)"], "\(name)")
            #expect(scan("get('x','\(link)\(name)=\(value)','\(key)')") == first, "\(name)")
            #expect(scan("[\(link)\(name)=\(value)](mailto:amy@fake-mail.com)") == email, "\(name)")
            #expect(scan("“\(link)\(name)=\(value)”,“amy@fake-mail.com”") == email, "\(name)")
            #expect(scan("‘\(link)\(name)=\(value)’,‘amy@fake-mail.com’") == email, "\(name)")
            #expect(scan("«\(link)\(name)=\(value)»,«amy@fake-mail.com»") == email, "\(name)")
        }
        #expect(scan("|\(link)pin=4829|amy@fake-mail.com|") == ["password River22x", "password 4829", "email amy@fake-mail.com"])
        #expect(scan("{\\\"url\\\":\\\"\(link)pin=4829\\\"}") == ["password River22x", "password 4829"])
    }

    /// Marks that do not enclose the link change nothing: these are all in the password.
    @Test(arguments: [
        "It's ", "My DB (staging): ", "see [1]: ", "He said \"hi,\" then ", "the users' link ", "use `x` here: ", "“note” ", "«note» ", "‘note’ ", "f(x) -> ", "a > b, ", "(a) \"b\" 'c' ", "{\"a\": 1} ", "<b>x</b", "\"b\"/", "'b'/", "\"a$\",",
    ])
    func marksInFrontOfALink(before: String) {
        for value in ["Xk9',mQ2!v", "Xk9\",mQ2!v", "Xk9`,mQ2!v", "Xk9)]mQ2!v", "Xk9]}mQ2!v", "Xk9</mQ2!v", "Xk9”,mQ2!v", "Xk9’,mQ2!v", "Xk9»,mQ2!v"] {
            #expect(scan("\(before)Server=db;Password=\(value);Encrypt=True") == ["password \(value)"], "\(before)\(value)")
            #expect(scan("\(before)https://fake.example/?password=River22x&client_secret=\(value)&page=2") == ["password River22x", "password \(value)"], "\(before)\(value)")
        }
    }

    /// In code only the mark that closes the link ends the password.
    @Test func marksAroundALink() {
        for value in ["Xk9)]mQ2!v", "Xk9',mQ2!v", "Xk9</mQ2!v", "Xk9],mQ2!v"] {
            #expect(scan("get(\"https://fake.example/?password=\(value)&page=2\",3)") == ["password \(value)"], "\(value)")
            #expect(scan("<a href=\"https://fake.example/?password=\(value)&page=2\">x</a>") == ["password \(value)"], "\(value)")
            #expect(scan("<b>\"https://fake.example/?password=\(value)&page=2\"</b>") == ["password \(value)"], "\(value)")
        }
        #expect(scan("(https://fake.example/?password=Xk9)mQ2!v&page=2)") == ["password Xk9)mQ2!v"])
        #expect(scan("<td>https://fake.example/?password=Xk9</4mQ2!v&page=2</td>") == ["password Xk9</4mQ2!v"])
        #expect(scan("<td class=\"a\">https://fake.example/?password=River22x&client_secret=Blue!44zz</td><td>amy@fake-mail.com</td>") == ["password River22x", "password Blue!44zz", "email amy@fake-mail.com"])
    }

    /// Two quotes stand for one in the password, and ":( " opens nothing. A ")" ends the
    /// first value only when something new opens before the next part.
    @Test func marksThatBelongToThePassword() {
        for (open, value) in [("'", "Pa''ssw0rd9"), ("\"", "Pa\"\"ssw0rd9"), ("'", "Summer2024''x"), ("\"", "Summer2024\"\"x"), ("it fails :( ", "Xk9).mQ2v"), ("it fails :( ", "Summer2024).x"),
                              ("it works =[ ", "Summer2024].x"), ("(", "Xk9).mQ2v"), ("(", "Summer2024).x")] {
            let end = open.count == 1 && open != "(" ? open : ""
            #expect(scan("\(open)Server=db;Password=\(value);Encrypt=True\(end)") == ["password \(value)"], "\(open)\(value)")
        }
        #expect(scan("\"Server=db;Password=River22x;SslPassword=Summer2024\"\"x\"") == ["password River22x", "password Summer2024\"\"x"])
        #expect(scan("{\"a\":\"https://fake.example/?password=River22x&client_secret=Blue!44zz\"\",\"b\":\"amy@fake-mail.com\"}") == ["password River22x", "password Blue!44zz", "email amy@fake-mail.com"])
        #expect(scan("sad :( https://fake.example/?password=River22x&client_secret=Summer2024).x&page=2") == ["password River22x", "password Summer2024).x"])
        #expect(scan("foo( https://fake.example/?password=River22x&client_secret=Blue!44zz);x='amy@fake-mail.com'") == ["password River22x", "password Blue!44zz", "email amy@fake-mail.com"])
        #expect(scan("[a](https://fake.example/?password=River22x),[b](https://fake.example/?x=1&y=2)") == ["password River22x"])
        // A short password for tests does not hide the real one in the same line.
        #expect(scan("[\"https://fake.example/?password=12345\",\"https://fake.example/?password=River22x&b=2\"]") == ["password River22x"])
        #expect(scan("{\"dev\":\"Server=a;User=sa;Password=root\",\"mail\":\"amy@fake-mail.com\",\"prod\":\"Server=b;User=sa;Password=River22x;Encrypt=True\"}") == ["email amy@fake-mail.com", "password River22x"])
        #expect(scan("https://fake.example/?password=River22x&otp=enabled&pin=Required&page=2") == ["password River22x"])
        #expect(scan("https://fake.example/?password=River22x&otp=KXQZPLMB&pin=rex!dog&page=2") == ["password River22x", "password KXQZPLMB", "password rex!dog"])
    }

    /// A bracket, a quote or a symbol in a later value, or in the only one.
    @Test func moreMarksThatBelongToThePassword() {
        // `\"` in code inside code: it ends the value only where it was opened, and not before a letter.
        #expect(scan(#""{\"db\":\"Server=db;Password=Passw0rd\"x9;Encrypt=True\"}""#) == [#"password Passw0rd\"x9"#])
        #expect(scan(#"say \"hi\" Server=db;Password=Passw0rd\"!x9;Encrypt=True"#) == [#"password Passw0rd\"!x9"#])
        // Too short, so the ";" may belong to it, but never the card behind the closing quote.
        for name in ["password", "contrasena"] {
            #expect(scan("{\"url\":\"Server=db;\(name)=4829;Encrypt=True\",\"card\":\"4111 1111 1111 1111\"}") == ["password 4829;Encrypt=True", "creditCard 4111 1111 1111 1111"])
        }
        // With another secret behind it, it is a list. In plain text nobody knows.
        #expect(scan("{\"db\":\"Server=db;pass=River22x;pwd=4829;primary_key=Blue&Green7;x=1\"}") == ["password River22x", "password Blue&Green7"])
        #expect(scan("Server=db;password=River;Rock=22") == ["password River;Rock=22"])
        #expect(scan("Server=db;password=ab1;newPassword=River#22") == ["password ab1;newPassword=River#22"])
        // 5 characters and the end of the sentence are no password.
        #expect(scan("(Server=db;Password=Xk9Q2).").isEmpty && scan("(Server=db;Password=Xk9Q2). Then").isEmpty)
        let link = "https://fake.example/?password=River22x&"
        #expect(scan("(\(link)client_secret=Xk9).mQ2v&page=2)") == ["password River22x", "password Xk9).mQ2v"])
        #expect(scan("(\(link)client_secret=Xk9).mQ2v)") == ["password River22x", "password Xk9).mQ2v"])
        #expect(scan("it fails ;( Server=db;Password=River22x;SslPassword=Xk9).mQ2v") == ["password River22x", "password Xk9).mQ2v"])
        #expect(scan("(\(link)client_secret=Summer2024).x&page=2)") == ["password River22x", "password Summer2024).x"])
        #expect(scan("(\(link)client_secret=Blue!44zz),see") == ["password River22x", "password Blue!44zz"])
        #expect(scan("[x](\(link)client_secret=4829),see-here-22") == ["password River22x"])
        // A new text opens behind the bracket, although the line has a next part.
        for next in [",https://b.fake.example/?user=bob&page=2", ";https://b.fake.example/?user=bob&page=2", ",see-here&page=2", ".then'x'&page=2", ".then<b>x&page=2", ".then{x&page=2"] {
            #expect(scan("[a](\(link)token=Blue!44zz)\(next)") == ["password River22x", "password Blue!44zz"], "\(next)")
        }
        #expect(scan("[a](https://fake.example/?password=River22x),https://b.fake.example/?user=bob&page=2") == ["password River22x"])
        #expect(scan("(Server=db;Password=Summer2024),x;Encrypt=True)") == ["password Summer2024),x"])
        for name in ["password", "contraseña"] {
            #expect(scan("'https://fake.example/?\(name)=Kot'!55x&page=1'") == ["password Kot'!55x"], "\(name)")
        }
        #expect(scan(#"{"url":"\#(link)token=River22\\","pin":"482913"}"#) == ["password River22x", #"password River22\\"#])
        for after in ["|cat", "&& ls", ">out", ".", "`", "\\n"] {
            #expect(scan("x='Server=db;Password=River22x;SslPassword=Blue!44zz''\(after) amy@fake-mail.com") == ["password River22x", "password Blue!44zz", "email amy@fake-mail.com"], "\(after)")
        }
        for mark in "!#$%*+-=?@^_~/([{<" {
            for start in ["Pa", "Passw0rd"] {
                #expect(scan("'Server=db;Password=\(start)''\(mark)word9x;Encrypt=True'") == ["password \(start)''\(mark)word9x"], "\(mark)")
            }
        }
        for (before, after) in [("{'db':'", "','user':'amy@fake-mail.com'}"), ("x='", "' # amy@fake-mail.com")] {
            #expect(scan("\(before)Server=db;User=sa;Password=River22x;SslPassword=Blue!44zz''\(after)").last == "email amy@fake-mail.com", "\(before)")
        }
        #expect(scan("{\"db\":\"Server=a;Password=Passw0rd\\\"!x;Encrypt=True\"}") == ["password Passw0rd\\\"!x"])
        #expect(scan("{\"db\":\"Server=a;Password=Passw0rd\\\"!x\",\"to\":\"amy@fake-mail.com\"}") == ["password Passw0rd\\\"!x", "email amy@fake-mail.com"])
    }

    /// `{"url":"…?password=River22x","token":"…"}`: nothing else in the link ends the value.
    @Test func oneValueInCode() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        for start in ["https://fake.example/login?password=", "https://fake.example/login?user=amy&password=", "Server=db;Password=", "https://fake.example/login?pwd="] {
            for value in ["River22x", "River#22!", "Ri'ver22x", "River)22x"] {
                let first = ["password \(value)"]
                #expect(scan("{\"url\":\"\(start)\(value)\",\"token\":\"\(key)\"}") == first + ["apiKey \(key)"], "\(start)\(value)")
                #expect(scan("{\"url\":\"\(start)\(value)\",\"to\":\"amy@fake-mail.com\"}") == first + ["email amy@fake-mail.com"], "\(start)\(value)")
                #expect(scan("{\"url\":\"\(start)\(value)\",\"password\":\"Blue!44zz\"}") == first + ["password Blue!44zz"], "\(start)\(value)")
                #expect(scan("\"{\\\"url\\\":\\\"\(start)\(value)\\\",\\\"to\\\":\\\"amy@fake-mail.com\\\"}\"") == first + ["email amy@fake-mail.com"], "\(start)\(value)")
                #expect(scan("<td>\(start)\(value)</td><td>amy@fake-mail.com</td>") == first + ["email amy@fake-mail.com"], "\(start)\(value)")
                #expect(scan("\(start)\(value)") == first, "\(start)\(value)")
            }
            #expect(scan("{\"url\":\"\(start)root\",\"password\":\"River22x\"}") == ["password River22x"], "\(start)")
            #expect(scan("{\"url\":\"\(start)root\",\"page\":\"River22x\"}") == [], "\(start)")
            #expect(scan("x=\"\(start)ab\"!x9$k") == ["password ab\"!x9$k"], "\(start)")
        }
        #expect(scan("[a](https://fake.example/?password=River22x),[b](https://fake.example/)") == ["password River22x"])
        #expect(scan("{\"url\":\"https://fake.example/?password=River22x\",\"phone\":\"212-555-0187\"}") == ["password River22x", "phone 212-555-0187"])
        #expect(scan("{\"url\":\"https://fake.example/212-555-0187\"}").isEmpty && scan("{\"a\":\"b\",\"url\":\"https://fake.example/\"212-555-0187\"}").isEmpty)
        // A Spanish or Russian name in a link ends its value at the same places.
        #expect(scan("https://fake.example/?contrasena=Kot!55x&next=1") == ["password Kot!55x"])
        #expect(scan("https://fake.example/?contrasena=River#22&token=Kot#55Fake&page=2") == ["password River#22", "password Kot#55Fake"])
        #expect(scan("{\"url\":\"https://fake.example/?contrasena=River#22&pwd=4829\",\"to\":\"amy@fake-mail.com\"}") == ["password River#22", "email amy@fake-mail.com"])
        #expect(scan("Server=db;contrasena = Kot!55x;Encrypt=True") == ["password Kot!55x"])
        #expect(scan("contrasena=Kot!55x&next=1") == ["password Kot!55x&next=1"])
        #expect(scan("https://fake.example/?contrasena = Kot!55x&next=1") == ["password Kot!55x"])
        // "pass", "pwd" and "pw" are ordinary words too, so the closing quote is no symbol of a password.
        for word in ["pass=weekend", "pwd=annual", "pw=season"] {
            #expect(scan("fetch(\"/api/tickets?\(word)\")").isEmpty && scan("open `https://fake.example/?\(word)`").isEmpty, "\(word)")
        }
        #expect(scan("conn = \"Server=db;Pwd=sunshine\"") == ["password sunshine"])
        // The last value of a link counts like the same one before a "&", whatever code comes behind it.
        for name in ["pass", "pwd", "pw", "password"] {
            let link = "https://fake.example/login?user=amy&\(name)=sunshine"
            for text in ["{\"url\":\"\(link)\",\"fps\":15}", "<a href=\"\(link)\">Login</a>", "get(\"\(link)\",timeout=5)", "{\\\"url\\\":\\\"\(link)\\\",\\\"x\\\":1}", "\(link)&page=2"] {
                #expect(scan(text) == ["password sunshine"], "\(text)")
            }
        }
        #expect(scan("(https://fake.example/?password=Xk9).mQ2v)") == ["password Xk9).mQ2v"])
        #expect(scan("(https://fake.example/?password=Summer2024).x)") == ["password Summer2024).x"])
    }

    /// A code of digits with a symbol in it, and a setting before a comma.
    @Test func codesAndSettings() {
        let link = "https://fake.example/?password=River22x&"
        for code in ["482913!Rk2", "4829?7x"] { #expect(scan("\(link)pin=\(code)&page=2") == ["password River22x", "password \(code)"]) }
        for end in ["!", "?", "! Then", "?)", "!\"", "!Please help", "?utm_source=mail", "?utm=2"] { #expect(scan("\(link)pin=482913\(end)") == ["password River22x", "password 482913"], "\(end)") }
        for end in ["", ",", ".", ");", ", then retry", "; then"] { #expect(scan("\(link)otp=enabled\(end)") == ["password River22x"], "\(end)") }
    }

    /// A quote or "<" in an earlier value does not close or open anything.
    @Test func marksInAnEarlierValue() {
        #expect(scan("get('https://fake.example/?password=O'Neil77&client_secret=Blue!44zz',{'token':'amy@fake-mail.com'})") == ["password O'Neil77", "password Blue!44zz", "email amy@fake-mail.com"])
        #expect(scan("get('?pwd=O'Neil77&password=River22x&client_secret=Blue!44zz',{'token':'amy@fake-mail.com'})") == ["password O'Neil77", "password River22x", "password Blue!44zz", "email amy@fake-mail.com"])
        #expect(scan("<td>?pwd=Secret<>1&password=River22x&client_secret=Blue!44zz</td><td>amy@fake-mail.com</td>") == ["password Secret<>1", "password River22x", "password Blue!44zz", "email amy@fake-mail.com"])
        #expect(scan("<td>?pwd=sunshine&client_secret=Secret<>1&password_verify=River22x</td><td>212-555-0187</td>") == ["password sunshine", "password Secret<>1", "password River22x", "phone 212-555-0187"])
        #expect(scan("<td>https://fake.example/?a=1>2&b=x<y&client_secret=River22x&password_check=Blue!44zz</td><td>amy@fake-mail.com</td>&b=1").last == "email amy@fake-mail.com")
    }

    /// A port and an email in the same link: "host:PASSWORD@domain" is a longer
    /// value, but the one with its own name is exact.
    @Test func aPortBeforeALaterValue() {
        #expect(scan("https://fake.example/?password=River22x&redirect_uri=http://localhost:3000&client_secret=Blue!44zz&login_hint=amy@fake-mail.com") == ["password River22x", "password Blue!44zz"])
        #expect(scan("Server=db;Password=River22x;Endpoint=sb://bus:main;SharedAccessKey=Blue!44zz;Email=amy@fake-mail.com") == ["password River22x", "password Blue!44zz"])
        #expect(scan("https://fake.example/?password=River22x&next=postgres://amy:Kot!55&client_secret=Blue@44x&page=2") == ["password River22x", "password Blue@44x"])
    }

    /// Two rules find the same text: nothing of the longer value gets lost.
    @Test func aLaterValueInALongerOne() {
        #expect(scan("https://fake.example/?password=River22x&contrasena=Kot!55x&pin=4829") == ["password River22x", "password Kot!55x", "password 4829"])
        #expect(scan("https://fake.example/?password=River22x&next=postgres://amy:Kot!55&pin=4829@db/app") == ["password River22x", "password Kot!55&pin=4829"])
        #expect(scan("?contrasena=Kot!55x&password=Blue!44zz&page=2") == ["password Kot!55x", "password Blue!44zz"])
        #expect(scan("Server=db;contrasena=Kot!55x;Password=Blue!44zz;page=2") == ["password Kot!55x", "password Blue!44zz"])
        #expect(scan("?contrasena=abc&password=Blue!44zz&page=2") == ["password Blue!44zz"])
        #expect(scan("?password=River22x&palabra_clave=zapatos-rojos&page=2") == ["password River22x"])
    }

    /// Brackets are only instructions when they stand around the whole value.
    @Test func bracketsInACommand() {
        for (text, value) in [("mysql -p'Secret<>' db", "Secret<>"), ("sshpass -p {RiverSide}] ssh a@b", "{RiverSide}]"), ("PGPASSWORD=$Kot22] psql", "$Kot22]"),
                              ("[x] PGPASSWORD=$Kot22] psql", "$Kot22]"), ("[x\nPGPASSWORD=$Kot22] psql", "$Kot22]"), ("curl -u amy:$River22] https://fake.example", "$River22]")] {
            #expect(scan(text) == ["password \(value)"], "\(text)")
        }
    }

    /// Codes can be short.
    @Test func shortCodes() {
        for name in ["pin", "PIN", "card_pin", "otp", "cvv", "cvc", "userPin", "userPIN", "smsOtp", "smsOTP", "pin2", "pin12"] {
            for value in ["123", "4829", "48291", "482913"] {
                #expect(scan("https://fake.example/login?password=River22x&\(name)=\(value)&page=2") == ["password River22x", "password \(value)"], "\(name) \(value)")
            }
            for value in ["48", "ab1", "4b29", ""] { #expect(scan("https://fake.example/login?password=River22x&\(name)=\(value)&page=2") == ["password River22x"], "\(name) \(value)") }
        }
        for name in ["spin", "SHIPPIN", "laptop", "TOTP", "pinned", "page", "key", "password2", "pin123", "answer"] {
            #expect(scan("https://fake.example/login?password=River22x&\(name)=4829&page=2") == ["password River22x"], "\(name)")
        }
    }

    /// Every word of instructions: "my_password", "your_senha_here".
    @Test(arguments: ["your", "you", "my", "the", "db", "user", "admin", "root", "some", "client", "access", "api", "app", "new", "real", "super", "top", "url", "encoded", "escaped", "personal", "auth", "secret"])
    func wordsBeforePassword(word: String) {
        for value in ["\(word)_password", "\(word.uppercased())-PASSWORD", "\(word)password"] {
            #expect(scan("postgres://amy:\(value)@db/app") == [] && scan("curl -u amy:\(value) https://fake.example") == [] && scan("sshpass -p \(value) ssh amy@h") == [], "\(value)")
        }
        #expect(scan("postgres://amy:\(word)_river@db/app") == ["password \(word)_river"])
    }

    @Test(arguments: ["password", "passwd", "passphrase", "passcode", "passwords", "pass", "pwd", "pw", "secret", "token", "key", "credential", "credentials", "value", "x-oauth-basic", "passwort", "kennwort", "senha", "contraseña", "contrasena", "clave", "mot-de-passe", "motdepasse", "пароль"])
    func wordsForPassword(word: String) {
        for value in ["your_\(word)", "<your_\(word)>", "my-\(word)-here", "your-\(word)-goes-here", "your_redis_\(word)", "your_ab_\(word)", "your_twelveletter_\(word)", "your_old_redis_\(word)"] {
            #expect(scan("postgres://amy:\(value)@db/app") == [], "\(value)")
        }
        #expect(scan("postgres://amy:your_\(word)22@db/app") == ["password your_\(word)22"])
        // At most two words of 2 to 12 letters between "your" and "password".
        for value in ["your_thirteenwords_\(word)", "your_x_\(word)", "your_old_redis_server_\(word)"] {
            #expect(scan("postgres://amy:\(value)@db/app") == ["password \(value)"], "\(value)")
        }
    }

    /// The password is not here: it is a variable, a port, a folder or a link.
    @Test(arguments: [
        "$DB_PASS", "${DB_PASS}", "${DB-River#22}", "$(cat/pass2.txt)", "$env:DB_PASS2", "%DB_PASS2%", "{{db_pass#2}}", "$HOME/data#2",
        "3306:3306", "80:80", "65535:65535", "3306:3306/tcp", "1.1.1.1:80:80", "255.255.255.255:3306:3306", "8000-8010:8000-8010", "$PORT:3306", "1.1.1.1:$PORT:80", "255.255.255.255:$PORT:3306", "65535:$PORT", "80:$PORT", "${PORT}:3306/tcp", "$A:$B:80",
        "/data/db1", "~/data/db1", "./data/db1", "../data/db1", "C:\\data\\db1", "https://fake.example/a?b=1",
    ])
    func notAPassword(value: String) {
        for command in ["mysql -u root -p \(value)", "mysql -u root -p\(value)", "sshpass -p \(value) ssh amy@h", "sshpass -p \"\(value)\" ssh amy@h", "docker login -u amy -p \"\(value)\"", "redis-cli -a \(value) ping"] {
            #expect(scan(command) == [], "\(command)")
        }
        if "$%{".contains(value.first!), !value.contains("/") { #expect(scan("postgres://amy:\(value)@db/app") == [], "\(value)") }
    }

    /// Almost a port: one digit, six digits, no address.
    @Test(arguments: ["1:33066", "33066:1", "482913:3306", "3306:482913", "1.1.11:3306:80x", "1.1.1:$PORT:3306!", "3306:3306/tcpx", "$PORT:3306/tcpx", "$PORT:3306/tx"])
    func almostAPort(value: String) {
        #expect(scan("sshpass -p \(value) ssh amy@h") == ["password \(value)"])
    }

    /// The longest names of the next part.
    @Test func longNames() {
        let name = String(repeating: "a", count: 41)
        #expect(scan("https://fake.example/?password=River#22&\(name)=1") == ["password River#22"])
        #expect(scan("Server=db;Password=River#22;\(name)=1") == ["password River#22"])
        #expect(scan("Server=db;Password=River#22;a \(name) b \(name)=1") == ["password River#22"])
    }

    /// Each command alone in a text.
    @Test func everyCommandAlone() {
        for start in ["mysql -u root -p", "mariadb -u root -p", "mongosh -u amy -p ", "sshpass -p ", "docker login -u amy -p ", "podman login -u amy -p ", "redis-cli -a ", "sqlcmd -S db -P ", "net use Z: \\\\nas\\share ", "curl -u amy:",
                      "htpasswd -b file amy ", "PGPASSWORD=", "SSHPASS=", "REDISCLI_AUTH="] {
            #expect(scan(start + "River#22x /user:amy") == ["password River#22x"], "\(start)")
        }
        #expect(scan("net user amy River#22x /add") == ["password River#22x"])
        #expect(scan("echo River#22x | sudo -S ls") == ["password River#22x"])
    }

    @Test func portsInLinks() {
        #expect(scan("postgres://amy:3)River#22@db/app") == ["password 3)River#22"], "not a port: one digit")
        #expect(scan("postgres://amy:482913)River@db/app") == ["password 482913)River"], "not a port: six digits")
        for link in ["http://localhost:80](mailto:amy@db)", "http://localhost:65535](mailto:amy@db)", "docker://ubuntu:22.04.3-slim@prod"] { #expect(scan(link).contains { $0.hasPrefix("password") } == false, "\(link)") }
        #expect(scan("postgres://amy:22.River@db/app") == ["password 22.River"])
    }

    @Test(arguments: [
        "docker login -u amy -p YOUR_TOKEN", "echo YOUR_TOKEN | docker login -u amy --password-stdin",
        "sshpass -p 'your_secret' ssh a@b", "sshpass -p MyPassword ssh a@b",
        "docker run --name mysql -p 3306:$DB_PORT mysql", "docker run --name mysql -p $MYSQL_PORT:$MYSQL_PORT mysql",
        "docker run --name mysql -p 127.0.0.1:$PORT:3306 mysql", "docker run --name mysql -p ${PORT}:3306/tcp mysql",
        "docker run --name mysql -p 3306:${DB_PORT} mysql",
        // In brackets, or the brackets stand around the command.
        "docker login -u amy -p [YOUR_TOKEN]", "docker login -u amy -p {your-token}", "sshpass -p \"(your_secret)\" ssh a@b", "docker login -u amy -p \"<my-secret>\"",
        "[mysql -p${DB_SECRET}]", "[mysql -u root -p$DB_SECRET]", "[sshpass -p \"${SSH_SECRET}\"]", "[PGPASSWORD=$DB_SECRET]",
        "redis://default:your_redis_password@h:6379", "redis://default:your_redis_server_password@h:6379", "postgres://postgres:your_postgres_password@db/x",
    ])
    func instructionsAndPortsStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    /// With a symbol or a digit it can be a real one.
    @Test(arguments: ["MyPassword!", "Secret22", "[River#22]", "[Secret22]", "$River#22]", "River22x]"])
    func weakPasswordsInACommand(value: String) {
        #expect(scan("sshpass -p \(value) ssh a@b") == ["password \(value)"])
    }

    @Test(arguments: ["postgres://admin:River22x@db/app", "mysql -u root -pRiver22x shop"])
    func titlesAndAnswers(text: String) throws {
        #expect(Masker.maskTitle(text, detectors: []) == text.replacingOccurrences(of: "River22x", with: "********"))
        #expect(scan("River22x does not work", answer: "Try \(text)") == ["password River22x"])
        let chat = Conversation(id: "c", title: "River22x fails", createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "u", role: .user, text: text, createdAt: nil)])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        #expect(ScanReport(conversations: [chat], findings: findings).findings.first?.conversationTitle == "******** fails")
    }

    /// 8x more text should take about 8x longer; quadratic code would take 64x.
    @Test(arguments: [
        "a://", "a://b:", "a://b:cccccc@", "a-", "x:y@", "mysql ", "mysql -p", "mysql -p ", "mysql \\\n", "curl -u a:", "curl -u \"a:", "sudo echo a ", "sudo echo a | ", "PGPASSWORD=a;", "PGPASSWORD=\"a;", "SSHPASS=a&&",
        "curl \"a;b\" ", "curl 'a ", "mysql \"a\"", "mysql -pa**", ";password=a;b c", "redis://:River22x@\"",
        "echo a | sudo ", "net use ", "net use \\\\a ", "htpasswd -b ", "htpasswd -b a b ", "sshpass -p ", "docker login ", "?password=a&", ";password=River22x;b=",
        // A quote that is never closed, and no space: the value does not end.
        ";PGPASSWORD=\"" + String(repeating: "aB3", count: 70), " mysql -p\"" + String(repeating: "aB3", count: 70), " sshpass -p'" + String(repeating: "aB3", count: 70),
        "&password=River22x&pin=4829", "&password=River22x&client_secret=" + String(repeating: "aB3", count: 90),
    ])
    func manyPartsScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = String(repeating: piece, count: bytes / piece.utf8.count)
            return (0..<3).map { _ in
                let start = Date()
                _ = scan(text)
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let small = max(bestTime(10_000), 0.005)
        let large = bestTime(80_000)
        #expect(large < small * 25, "10 KB: \(small) s, 80 KB: \(large) s")
    }
}
