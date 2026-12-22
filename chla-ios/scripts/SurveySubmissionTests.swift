// Run from chla-ios:
// mkdir -p build && swiftc CHLA-iOS/Models/SurveySubmission.swift scripts/SurveySubmissionTests.swift -o build/survey-tests && build/survey-tests
import Foundation

@main
enum SurveySubmissionTests {
    static func main() throws {
        var answers = SurveyAnswers()
        answers.previousResources = " \n "
        precondition(answers.isEmpty)
        answers.toggleRating(1, for: .informationImprovement)
        precondition(!answers.isEmpty)
        answers.toggleRating(1, for: .informationImprovement)
        precondition(answers.isEmpty)

        answers.previousResources = "  Biblioteca  "
        precondition(!answers.isEmpty)
        let textOnly = try payload(answers)
        precondition(textOnly["survey_version"] as? Int == 2)
        precondition(textOnly["previous_resources"] as? String == "Biblioteca")
        precondition(textOnly["information_improvement"] == nil)
        precondition(textOnly["confidence_improvement"] == nil)

        for score in 1...5 {
            answers.ratings = [.informationImprovement: score, .confidenceImprovement: 6 - score]
            let json = try payload(answers)
            precondition(json["information_improvement"] as? Int == score)
            precondition(json["confidence_improvement"] as? Int == 6 - score)
            precondition(json["locale"] as? String == "es")
            precondition(json["platform"] as? String == "ios")
            precondition(Set(json.keys) == [
                "survey_version", "diagnosis", "information_improvement", "confidence_improvement",
                "previous_resources", "unmet_needs", "improvements", "additional_comments", "locale", "platform"
            ])
        }
        answers.ratings = [.informationImprovement: 0, .confidenceImprovement: 6]
        let invalid = try payload(answers)
        precondition(invalid["information_improvement"] == nil)
        precondition(invalid["confidence_improvement"] == nil)
        print("Survey submission tests passed")
    }

    private static func payload(_ answers: SurveyAnswers) throws -> [String: Any] {
        let survey = SurveySubmission(answers: answers, languageCode: "es", appVersion: nil)
        let data = try JSONEncoder().encode(survey)
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}
