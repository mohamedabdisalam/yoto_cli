import Testing
import ArgumentParser
@testable import SpoolCLI

@Suite struct ParsingTests {
    @Test func addParsesURLsAndTitle() throws {
        let command = try Spool.parseAsRoot(["add", "a", "b", "--new", "Bedtime"])
        let add = try #require(command as? Add)
        #expect(add.urls == ["a", "b"])
        #expect(add.title == "Bedtime")
        #expect(add.dryRun == false)
        #expect(add.maxMinutes == 90)
    }

    @Test func addParsesDryRunAndMaxMinutes() throws {
        let command = try Spool.parseAsRoot(["add", "a", "--new", "X", "--dry-run", "--max-minutes", "120"])
        let add = try #require(command as? Add)
        #expect(add.dryRun)
        #expect(add.maxMinutes == 120)
    }

    @Test func addRequiresNewOrTo() {
        #expect(throws: (any Error).self) { _ = try Spool.parseAsRoot(["add", "a"]) }
    }

    @Test func addParsesTo() throws {
        let add = try #require(try Spool.parseAsRoot(["add", "a", "--to", "JoJo ThanksGiving"]) as? Add)
        #expect(add.to == "JoJo ThanksGiving")
        #expect(add.title == nil)
        #expect(add.urls == ["a"])
    }

    @Test func addRequiresURLs() {
        #expect(throws: (any Error).self) { _ = try Spool.parseAsRoot(["add", "--new", "X"]) }
    }

    @Test func addRejectsZeroMaxMinutes() {
        #expect(throws: (any Error).self) {
            _ = try Spool.parseAsRoot(["add", "a", "--new", "X", "--max-minutes", "0"])
        }
    }

    @Test func addRejectsBothNewAndTo() {
        #expect(throws: (any Error).self) {
            _ = try Spool.parseAsRoot(["add", "a", "--new", "X", "--to", "card"])
        }
    }

    @Test func authLoginParsesClientID() throws {
        let command = try Spool.parseAsRoot(["auth", "login", "--client-id", "x"])
        let login = try #require(command as? Login)
        #expect(login.clientID == "x")
    }

    @Test func authLoginWithoutClientID() throws {
        let login = try #require(try Spool.parseAsRoot(["auth", "login"]) as? Login)
        #expect(login.clientID == nil)
    }

    @Test func otherSubcommandsParse() throws {
        #expect(try Spool.parseAsRoot(["auth", "status"]) is Status)
        #expect(try Spool.parseAsRoot(["auth", "logout"]) is Logout)
        #expect(try Spool.parseAsRoot(["ls"]) is List)
        #expect(try Spool.parseAsRoot(["doctor"]) is DoctorCommand)
    }
}
