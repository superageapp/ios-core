import Testing
@testable import SuperAgeCore

@Suite("Body composition evidence and effective contributions")
struct FitnessAgeBodyCompositionTests {
    private let calculator = FitnessAgeCalculator()
    private let profile = FitnessAgeProfile(chronologicalAge: 46.5, biologicalSex: .male)

    @Test("224 input sensitivity grid excludes BMI from raw scores, age and confidence")
    func sensitivityGrid() throws {
        var evaluated = 0
        let height = 177.8
        let leanMass = 81.6466266
        let index = leanMass / ((height / 100) * (height / 100))
        for age in [25, 40, 55, 70] {
            for sex in [FitnessAgeBiologicalSex.male, .female] {
                let reference = FitnessAgeScoring.referenceSex(from: sex)
                let profile = FitnessAgeProfile(chronologicalAge: age, biologicalSex: sex)
                let lean = FitnessAgeScoring.scoreLeanMassIndex(leanMassIndex: index, age: age, sex: reference)
                for fat in [10.0, 12, 22, 32] {
                    // This is a sensitivity test. Hold tissue inputs fixed while
                    // varying the supplied BMI independently of weight and fat.
                    var input = FitnessAgeInput(
                        profile: profile,
                        metrics: .init(bodyFatPercentage: fat, leanBodyMass: leanMass, height: height),
                        configuration: .compatibilityV1
                    )
                    let baseline = calculator.calculate(input)
                    let fatScore = FitnessAgeScoring.scoreBodyFatPercentage(bodyFat: fat, age: age, sex: reference)
                    let expected = (0.60 * fatScore + 0.25 * lean) / 0.85
                    for bmi in [18.5, 24.9, 28.69675, 30, 30.01, 31, 35] {
                        input.metrics.bodyMassIndex = bmi
                        let result = calculator.calculate(input)
                        let composition = try #require(result.domainScores[.bodyComposition])
                        #expect(result == baseline)
                        #expect(abs(composition.score - expected) < 1e-10)
                        #expect(composition.keyMetrics["bodyMassIndex"] == nil)
                        #expect(result.metricsUsed == 2 && result.totalPossibleMetrics == 29)
                        evaluated += 1
                    }
                }
            }
        }
        #expect(evaluated == 224)
    }

    @Test("Waist cap survives every composition subset and other-domain availability mask")
    func contributionBound() throws {
        let otherDomains: [FitnessAgeDomain] = [.cardiovascular, .activity, .recovery, .lifestyle]
        for mask in 0..<16 {
            let excluded = Set(otherDomains.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? $0.element : nil })
            var profile = profile
            profile.excludedDomains = excluded
            let available = FitnessAgeDomain.allCases.filter { !excluded.contains($0) }
            let budget = 0.18 / available.reduce(0.0) { $0 + $1.defaultWeight }
            for flags in 0..<16 {
                let fat = flags & 1 != 0
                let lean = flags & 2 != 0
                let glucose = flags & 4 != 0
                let bmi = flags & 8 != 0
                var input = FitnessAgeInput(profile: profile, metrics: .init(
                    restingHeartRate: 60, averageHeartRate: 75, exerciseTime: 30,
                    bodyFatPercentage: fat ? 18 : nil, leanBodyMass: lean ? 64 : nil,
                    height: 175, bodyMassIndex: bmi ? 31 : nil, bloodGlucose: glucose ? 90 : nil,
                    isSmoker: false, waistToHeightRatio: 0.50
                ))
                let high = calculator.calculate(input)
                input.metrics.waistToHeightRatio = 0.90
                let low = calculator.calculate(input)
                #expect(high.domainScores.count == available.count)
                #expect(low.metricsUsed == high.metricsUsed && low.confidence == high.confidence)
                #expect(low.bodyCompositionWeights["bodyMassIndex"] == nil)
                #expect(low.domainScores[.bodyComposition]?.keyMetrics["waistToHeightRatio"] == 0.90)
                let domainWeight = try #require(low.effectiveDomainWeights()[.bodyComposition])
                let waistWeight = try #require(low.bodyCompositionWeights["waistToHeightRatio"])
                let effective = domainWeight * waistWeight
                #expect(effective <= 0.15 * budget + 1e-12)
                #expect(abs(high.overallScore - low.overallScore - 100 * effective) < 1e-10)
                let primary = (fat ? 0.6 : 0.0) + (lean ? 0.25 : 0.0)
                let glucoseShare = glucose ? (primary > 0 ? 0.15 / (primary + 0.15) : 0.15) : 0
                let isolatedWaist = mask == 0 && !glucose && primary == 0
                let expected = isolatedWaist ? 0 : budget * 0.15 * (1 - glucoseShare)
                #expect(abs(effective - expected) < 1e-12)
                let glucoseContribution = (low.bodyCompositionWeights["bloodGlucose"] ?? 0) * domainWeight
                #expect(abs(glucoseContribution - budget * glucoseShare) < 1e-12)
                if mask > 0 {
                    let total = low.effectiveDomainWeights().values.reduce(0, +)
                    #expect(abs(total - 1) < 1e-12)
                }
                if isolatedWaist {
                    #expect(low.fitnessAge == profile.chronologicalAge && low.overallScore == 50)
                }
                input.metrics.waistToHeightRatio = nil
                let withoutWaist = calculator.calculate(input)
                #expect((withoutWaist.bodyCompositionWeights["bodyMassIndex"] != nil) == (bmi && !fat && !lean))
            }
        }
    }

    @Test("Estimated lean mass cannot add independent coverage or survive disabled sources")
    func provenanceAndConsent() throws {
        var input = FitnessAgeInput(profile: profile, metrics: .init(
            bodyFatPercentage: 20, leanBodyMass: 64, height: 175,
            bodyMassIndex: 31, waistToHeightRatio: 0.6
        ))
        let measured = calculator.calculate(input)
        input.metrics.leanMassIsEstimated = true
        let estimated = calculator.calculate(input)
        #expect(estimated.metricsUsed == measured.metricsUsed - 1)
        #expect(estimated.confidence == measured.confidence)
        #expect(estimated.domainScores == measured.domainScores)
        input.profile.disabledMetricIds = ["height"]
        let noHeight = calculator.calculate(input)
        #expect(noHeight.totalPossibleMetrics == 27)
        #expect(noHeight.bodyCompositionWeights == ["bodyFatPercentage": 1])
        input.profile.disabledMetricIds = ["body_fat", "waist_to_height_ratio"]
        let noFat = calculator.calculate(input)
        #expect(noFat.bodyCompositionWeights == ["bodyMassIndex": 1])
        input.metrics.leanMassIsEstimated = false
        #expect(calculator.calculate(input).bodyCompositionWeights == ["leanMassIndex": 1])
        input.profile.disabledMetricIds.insert("lean_mass")
        #expect(calculator.calculate(input).bodyCompositionWeights == ["bodyMassIndex": 1])
        input.profile.disabledMetricIds.insert("bmi")
        #expect(calculator.calculate(input).domainScores[.bodyComposition] == nil)
    }

    @Test("Bad inputs never suppress a valid fallback and valid zero scores remain observable")
    func invalidAndZero() {
        var input = FitnessAgeInput(profile: profile, metrics: .init(
            bodyFatPercentage: .nan, leanBodyMass: .infinity, height: 175, bodyMassIndex: 31,
            waistToHeightRatio: 0.39
        ))
        #expect(calculator.calculate(input).bodyCompositionWeights == ["bodyMassIndex": 1])
        input.metrics.bodyFatPercentage = 75
        let zero = calculator.calculate(input)
        #expect(zero.domainScores[.bodyComposition]?.score == 0)
        #expect(zero.bodyCompositionWeights == ["bodyFatPercentage": 1])
        #expect(zero.metricsUsed == 1)
    }

    @Test("A waist score crossing the focus threshold preserves the existing confidence rule")
    func focusConfidence() {
        var focused = profile
        focused.focusDomains = [.bodyComposition, .cardiovascular]
        var input = FitnessAgeInput(
            profile: focused,
            metrics: .init(averageHeartRate: 60, exerciseTime: 30, bodyMassIndex: 35, waistToHeightRatio: 0.50),
            configuration: .compatibilityV1
        )
        let above = calculator.calculate(input)
        input.metrics.waistToHeightRatio = 0.60
        let below = calculator.calculate(input)
        #expect(abs(above.confidence - 1.05 * below.confidence) < 1e-10)
        #expect(above.metricsUsed == below.metricsUsed)
        input.metrics.bodyMassIndex = 22
        #expect(calculator.calculate(input) == below)
    }

    @Test("Custom weights are capped and normalized before allocating waist impact")
    func customDomainWeights() throws {
        let configuration = FitnessAgeConfiguration(
            algorithmMode: .custom,
            domainWeights: [.bodyComposition: 0.75, .cardiovascular: 0.3, .activity: 0.1]
        )
        let result = calculator.calculate(.init(
            profile: profile,
            metrics: .init(averageHeartRate: 60, exerciseTime: 20, waistToHeightRatio: 0.6),
            configuration: configuration
        ))
        let weights = result.effectiveDomainWeights(configuration: configuration)
        #expect(abs(try #require(weights[.bodyComposition]) - 0.075) < 1e-10)
        #expect(abs(try #require(weights[.activity]) - 0.925 / 4) < 1e-10)
        #expect(abs(try #require(weights[.cardiovascular]) - 0.925 * 3 / 4) < 1e-10)
    }
}
