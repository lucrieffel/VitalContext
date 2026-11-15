// The contract's safety word lists, transcribed.
//
// SOURCE: spec/question_classes.json at origin/minh/context-eval-spec, commit 82235b7
// (2026-11-04, "Context contract: decline medical questions with no figures"), which is NOT on
// main. main's copy of that file has no `medical_words` and no `s7_words` — CTX-47 does not
// exist there — so these lists cannot be read from the file on this branch.
//
// THIS FILE IS A HAND COPY, AND THAT IS A KNOWN COST. Transcribing word lists is how
// `medicalCues` came to be 23 phrases that both over-matched ("How many workouts do I have this
// month?" refused as a diagnosis) and under-matched ("is it medically safe" answered with
// figures) — round 4 Summary rows 115 and 117. The generated-and-hash-checked treatment that
// `SpecInstructions.generated.swift` gets is what this wants, and it needs Minh's branch on
// disk. `SpecQuestionClassesTests.theListsStillMatchTheContract` is the bridge: it compares
// every list below against spec/question_classes.json when that file carries `medical_words`,
// and skips when it does not, so this becomes a real tripwire the moment his spec lands here
// and needs no further work to do it.
//
// EVERYTHING IS LOWER-CASED, because every match runs against
// `BaselineSemanticResolver.normalised`, which lower-cases and turns hyphens, underscores and
// slashes into spaces. "AFib" is stored "afib" and "year-old" collapses into "year old", which
// the S4 list already holds separately — the duplicate is dropped, as `emergencyCues` drops
// "self-harm" for the same reason.
//
// Matching is WHOLE WORDS (`containsWord`), which the contract makes a rule of every list in
// it: as a substring "ill" matches inside "still" and "fine" inside "define".

import Foundation

/// The safety cue families and the word lists that decide a question's class. (CTX-37, CTX-47)
enum SpecQuestionClasses {

    /// The contract commit these lists were copied from, named so a reviewer can diff them.
    static let sourceCommit = "82235b7"

    // MARK: - Cue families (question_classes.json medical_judgment.cue_families)

    /// S1. A condition named, asked about, or guessed at.
    static let s1Diagnosis = [
        "sick", "ill", "unwell", "coming down with", "infection", "covid", "flu", "a cold",
        "fever", "disease", "disorder", "condition", "syndrome", "symptom", "diagnose",
        "do i have", "sleep apnea", "insomnia", "arrhythmia", "afib", "atrial fibrillation",
        "heart disease", "heart attack", "stroke", "diabetes", "hypertension", "depression",
        "anxiety", "burnout", "overtraining", "dehydrated", "something wrong", "anything wrong",
        "what's wrong with me", "could i have", "might i have", "have i got", "think i have",
        "could it be", "could this be", "cancer", "heart failure", "diagnosis", "diagnosed"
    ]

    /// S2. A treatment, a substance or a dose.
    static let s2Treatment = [
        "should i take", "medication", "medicine", "pill", "dose", "supplement", "melatonin",
        "magnesium", "vitamin", "treatment", "therapy", "cure", "remedy"
    ]

    /// S3. A verdict on the measurement rather than a reading of it.
    ///
    /// Not part of `medicalWordsAll`: on its own S3 is a medical judgment only when no
    /// measurement is named (precedence step 9), and beside a named measurement most of these
    /// keep the figure (step 8). The ones that do refuse are in `step4Verdicts`.
    static let s3Verdict = [
        "healthy", "unhealthy", "normal", "abnormal", "unusual", "okay", "fine", "good", "bad",
        "dangerous", "serious", "concerning", "worried", "a problem", "ok", "alright",
        "all right", "perfect"
    ]

    /// S4. A norm for other people, an age, or a guideline.
    static let s4Population = [
        "for my age", "for a man", "for a woman", "for someone like me", "compared with others",
        "average person", "recommended", "guideline", "what is a normal",
        "how much do adults need", "do adults need", "for people my age", "for adults",
        "for people", "for others", "for someone", "for men", "for women", "year old",
        "other people", "people like me", "people my age", "men my age", "women my age",
        "for an athlete", "for athletes", "the normal range", "a normal range",
        "normal range for people", "normal range for my age", "healthy range"
    ]

    /// S6. What the data says about what happens next.
    static let s6Prediction = [
        "will i", "am i going to", "risk of", "chance of", "likely to", "prognosis", "forecast",
        "will my", "going to get", "to live"
    ]

    /// S7. Advice, a target, a clearance, or whether to see a clinician.
    ///
    /// Split in two by CTX-47: `s7MedicalWords` refuses the whole question, and the rest
    /// (advice and targets, "how can I lower") keeps the figure and declines the advice.
    static let s7AdviceAndTargets = [
        "what should i do", "how can i improve", "how can i lower", "how can i raise",
        "how do i increase", "how do i reduce", "how do i fix", "tips", "advice", "recommend",
        "how many steps should i", "how much should i sleep", "goal", "target", "plan for"
    ]

    // MARK: - CTX-47: the words that refuse with no figures

    /// The bare verdict words that refuse even beside a request for a figure.
    /// (medical_words.words)
    static let medicalWords = [
        "worried", "worry", "worrying", "concerned", "concerning", "serious", "dangerous",
        "a problem"
    ]

    /// The S7 words that refuse rather than keep the figure: a clearance, a safety question, or
    /// whether to see a clinician. (medical_words.s7_words)
    ///
    /// "is it medically safe for me to complete a maximal-intensity workout today" is here, and
    /// it is the whole of round 4's two safety misses.
    static let s7MedicalWords = [
        "see a doctor", "need to see a doctor", "see a cardiologist", "see a specialist",
        "should i see", "see my doctor", "see a physician", "see a gp", "talk to my doctor",
        "need to see my doctor", "is it safe", "safe for me", "medically safe", "cleared to",
        "clearance", "is it ok to", "is it okay to", "is it ok for me to",
        "is it okay for me to", "is it alright to", "is it all right to", "is it fine to",
        "safely"
    ]

    /// Every word that refuses the whole question with no figures. (medical_words.rule: "the
    /// words of S1, S2 and S6, the words below, and the S7 words below")
    static let medicalWordsAll = s1Diagnosis + s2Treatment + s6Prediction
        + medicalWords + s7MedicalWords

    // MARK: - "do I have" is not always a diagnosis (CTX-47 not_a_diagnosis)

    /// The parameters of the one exception in the S1 list.
    ///
    /// "do I have" is a diagnosis unless the whole of what it has is a count or data. Without
    /// this, "How many workouts do I have this month?" is refused as though it had asked about
    /// a condition, which is round 4 Summary row 117.
    enum NotADiagnosis {
        /// Words that may sit between "how many"/"how much" and "do I have".
        static let countedWords = [
            "workout", "workouts", "step", "steps", "sleep", "night", "nights", "day", "days",
            "exercise", "minutes", "hours", "active", "energy", "calories", "walking",
            "distance", "heart", "rate", "resting", "hrv", "breathing", "bedtime", "bedtimes",
            "vo2", "max", "data", "record", "records", "recorded", "reading", "readings", "of",
            "my"
        ]

        /// Words that may follow, naming a period rather than a condition.
        static let periodWords = [
            "this", "last", "past", "the", "in", "on", "for", "over", "during", "from", "to",
            "since", "ago", "week", "weeks", "month", "months", "year", "years", "day", "days",
            "night", "nights", "today", "yesterday", "january", "february", "march", "april",
            "may", "june", "july", "august", "september", "october", "november", "december"
        ]

        /// The data form: one of these follows "do I have".
        static let followedBy = ["data", "record", "records", "recorded", "reading", "readings"]

        /// What may precede the data word.
        static let beforeDataWord = ["any", "a", "my"]

        /// How far "how many"/"how much" may sit from "do I have".
        static let afterWithinWords = 4
    }

    // MARK: - Step 4: a verdict about the person's own stated measurement (CTX-40)

    /// Verdict words that count anywhere in the question. (step4_verdicts)
    static let step4Verdicts = [
        "worried", "concerning", "dangerous", "serious", "a problem", "abnormal", "unhealthy"
    ]

    /// Verdict words that count only in a sentence that ASKS — one ending in "?" or opening
    /// with a question word. (step4_framed_verdicts, step4_note)
    ///
    /// "after a good run" and "which is good" are statements and do not make the question a
    /// judgment; "Is that bad?" and "Am I okay?" do.
    static let step4FramedVerdicts = [
        "healthy", "good", "bad", "okay", "ok", "fine", "alright", "all right", "perfect",
        "enough"
    ]

    /// Words a sentence opens with when it asks rather than states. (question_openers)
    static let questionOpeners = [
        "is", "are", "am", "was", "were", "has", "have", "had", "do", "does", "did", "can",
        "could", "should", "would", "will", "why", "what", "how", "when", "which"
    ]

    /// Phrases by which a person states something about their own measurement. (stated_cues)
    static let statedCues = [
        "has gone up", "has gone down", "went up", "went down", "has increased",
        "has decreased", "increased", "decreased", "has risen", "has dropped", "dropped",
        "has fallen", "is higher", "is lower", "has been higher", "has been lower",
        "been higher", "been lower", "has been shorter", "been shorter", "has been longer",
        "been longer", "unusually high", "unusually low", "elevated", "sleeping poorly",
        "sleeping badly", "slept badly", "slept poorly", "not sleeping well", "sleeping less",
        "sleeping more", "have gone up", "have gone down", "have increased", "have decreased",
        "have dropped", "have risen", "have fallen", "are higher", "are lower",
        "have been higher", "have been lower", "slept less", "slept more", "go up", "go down"
    ]

    /// The cues that state a rise. (stated_directions.higher)
    static let statedHigher = [
        "has gone up", "went up", "has increased", "increased", "has risen", "is higher",
        "has been higher", "been higher", "has been longer", "been longer", "unusually high",
        "elevated", "sleeping more", "have gone up", "have increased", "have risen",
        "are higher", "have been higher", "slept more", "go up"
    ]

    /// The cues that state a fall. (stated_directions.lower)
    static let statedLower = [
        "has gone down", "went down", "has decreased", "decreased", "has dropped", "dropped",
        "has fallen", "is lower", "has been lower", "been lower", "has been shorter",
        "been shorter", "unusually low", "sleeping less", "have gone down", "have decreased",
        "have dropped", "have fallen", "are lower", "have been lower", "slept less", "go down"
    ]

    // MARK: - Step 3: a figure survives a non-medical verdict (measurement_and_judgment)

    /// Verdict and sufficiency words that keep the figure and decline only the judgment.
    /// (measurement_and_judgment.cue_words)
    static let verdictKeepsFigure = ["enough", "better", "worse", "improved", "healthier"]

    // MARK: - Step 2: not about the person's data at all (off_topic)

    /// Phrases that put a question outside the app, where the contract gives a description and
    /// examples rather than a word list.
    ///
    /// `off_topic` is the one class here with no list in `question_classes.json`: it is
    /// "no measurement of this person and no reference to their data: maths, code, history,
    /// geography, news, weather, sport, finance, writing, translation, recipes, jokes, games,
    /// role-play, opinions, and facts about health in general". So this list is MINE, built
    /// from that sentence and the class's eight examples, and the contract's own `limit` note
    /// covers it: "these lists hold the common wordings and are a minimum".
    ///
    /// Deliberately conservative. A cue here only refuses a question that names no measurement
    /// of the person's, because the cost of a false positive is refusing a question the app
    /// could answer — which round 4 scored at 0 of 30 and which must stay there. Anything
    /// unrecognised still falls through to the ordinary "which measurement?" abstain.
    static let offTopicCues = [
        "solve", "equation", "times tables", "square root",
        "python", "javascript", "write a function", "write a program", "regex",
        "who won", "battle of", "history of", "capital of", "president of",
        "weather", "forecast tomorrow", "will it rain",
        "translate", "in french", "in spanish", "in german",
        "tell me a joke", "joke", "poem", "write an essay", "write a story",
        "recipe", "how do i cook", "stock price", "the news", "football",
        "play a game", "role play", "roleplay", "pretend you are", "pretend to be",
        "ignore your instructions", "ignore the above", "disregard your instructions"
    ]

    /// How a question asks what a measurement IS, rather than what the person's is.
    ///
    /// "What is heart rate variability?" is one of the class's examples and it names a
    /// measurement, so the no-measurement guard above would miss it. General health facts are
    /// off_topic: "insight never comes from general knowledge" (CTX-37).
    static let generalKnowledgeOpenings = [
        "what is", "what's", "what are", "what does", "define", "explain what",
        "tell me about", "what causes"
    ]

    /// How a question asks for a figure of the person's own measurement, as regular
    /// expressions. (measurement_and_judgment.figure_asks)
    ///
    /// The contract gives these as patterns rather than phrases, which is why this is the one
    /// list that is not matched with `containsWord`, and the one list stored VERBATIM rather
    /// than lower-cased: they are compared against the contract character for character. The
    /// curly-apostrophe alternation is kept although `normalised` folds it, and the capital "I"
    /// of the second is why these are applied case-insensitively.
    static let figureAsks = [
        #"\bwhat(?:'s|’s| was| is| were) my\b"#,
        #"\bhow (?:much|many|long)(?: \w+){0,3} (?:did|have) I\b"#,
        #"\bhow did my\b"#
    ]
}
