package com.chla.kindd.data.survey

import com.chla.kindd.data.api.SurveyResponseRequest

enum class SurveyTextQuestion(val maxLength: Int) {
    DIAGNOSIS(1000),
    PREVIOUS_RESOURCES(4000),
    UNMET_NEEDS(4000),
    IMPROVEMENTS(4000),
    ADDITIONAL_COMMENTS(4000)
}

enum class SurveyRatingQuestion {
    EASE_OF_USE,
    HELPFULNESS,
    INFORMATION_IMPROVEMENT,
    CONFIDENCE_IMPROVEMENT,
    NEEDS_ADDRESSED;

    companion object {
        val ratingRange = 1..5
    }
}

data class SurveyAnswers(
    val texts: Map<SurveyTextQuestion, String> = emptyMap(),
    val ratings: Map<SurveyRatingQuestion, Int> = emptyMap()
) {
    val isEmpty: Boolean
        get() = texts.values.all(String::isBlank) && ratings.isEmpty()

    fun text(question: SurveyTextQuestion): String = texts[question].orEmpty()

    fun toRequest(locale: String, appVersion: String): SurveyResponseRequest = SurveyResponseRequest(
        diagnosis = answerText(SurveyTextQuestion.DIAGNOSIS),
        easeOfUse = ratings[SurveyRatingQuestion.EASE_OF_USE],
        helpfulness = ratings[SurveyRatingQuestion.HELPFULNESS],
        informationImprovement = ratings[SurveyRatingQuestion.INFORMATION_IMPROVEMENT],
        confidenceImprovement = ratings[SurveyRatingQuestion.CONFIDENCE_IMPROVEMENT],
        needsAddressed = ratings[SurveyRatingQuestion.NEEDS_ADDRESSED],
        previousResources = answerText(SurveyTextQuestion.PREVIOUS_RESOURCES),
        unmetNeeds = answerText(SurveyTextQuestion.UNMET_NEEDS),
        improvements = answerText(SurveyTextQuestion.IMPROVEMENTS),
        additionalComments = answerText(SurveyTextQuestion.ADDITIONAL_COMMENTS),
        locale = locale,
        appVersion = appVersion
    )

    private fun answerText(question: SurveyTextQuestion): String? =
        texts[question]?.trim()?.take(question.maxLength)?.takeIf(String::isNotEmpty)
}

enum class SurveySubmitResult {
    SUCCESS,
    RATE_LIMITED,
    FAILED
}

fun surveyLocale(languageTag: String): String =
    if (languageTag.lowercase().startsWith("es")) "es" else "en"
