import Testing
@testable import ContextApplication

@Suite("Fuzzy matching")
struct FuzzyMatchTests {
    private func score(_ query: String, _ text: String) -> Int? {
        FuzzyMatch.score(query, fields: [text])
    }

    @Test func ranksMatchKinds() throws {
        let exact = try #require(score("paper", "paper"))
        let prefix = try #require(score("graph", "graph coloring paper"))
        let wordPrefix = try #require(score("color", "graph coloring paper"))
        let initials = try #require(score("gcp", "graph coloring paper"))
        let substring = try #require(score("olor", "graph coloring paper"))
        let scattered = try #require(score("gpr", "graph coloring paper"))
        #expect(exact > prefix)
        #expect(prefix > wordPrefix)
        #expect(wordPrefix > initials)
        #expect(initials > substring)
        #expect(substring > scattered)
    }

    @Test func shorterPrefixMatchesRankHigher() throws {
        #expect(try #require(score("algo", "algorithms")) > #require(score("algo", "algorithms course notes")))
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(score("CAFE", "Café Notes") != nil)
        #expect(score("résumé", "Resume") != nil)
    }

    @Test func everyQueryWordMustMatch() {
        let fields = ["Graph Coloring Paper", "Research", "activate open"]
        #expect(FuzzyMatch.score("act graph", fields: fields) != nil)
        #expect(FuzzyMatch.score("graph teaching", fields: fields) == nil)
    }

    @Test func earlierFieldsCountMore() throws {
        let inTitle = try #require(FuzzyMatch.score("research", fields: ["Research", "Other"]))
        let inKeywords = try #require(FuzzyMatch.score("research", fields: ["Other", "Research"]))
        #expect(inTitle > inKeywords)
    }

    @Test func rejectsNonMatches() {
        #expect(score("xyz", "graph coloring paper") == nil)
        #expect(score("q", "graph") == nil)
        #expect(score("gcp", "") == nil)
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(FuzzyMatch.score("   ", fields: ["anything"]) == 0)
    }
}
