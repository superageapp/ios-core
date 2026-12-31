/// The scoring and explanation paths share one allocation. All weights are
/// expressed as fractions. Partial waist evidence can leave budget unused.
struct BodyCompositionWeights {
    let metricWeights: [String: Double]
    let budgetShare: Double

    init(observations: [String: Double]) {
        let fat = observations["bodyFatPercentage"] != nil ? 0.60 : 0
        let lean = observations["leanMassIndex"] != nil ? 0.25 : 0
        let bmi = observations["bodyMassIndex"] != nil && fat + lean == 0 ? 0.50 : 0
        let glucose = observations["bloodGlucose"] != nil ? 0.15 : 0
        let waist = observations["waistToHeightRatio"] != nil ? 0.15 : 0
        var weights: [String: Double] = [:]
        if waist == 0 {
            let total = bmi + fat + lean + glucose
            if bmi > 0 { weights["bodyMassIndex"] = bmi / total }
            if fat > 0 { weights["bodyFatPercentage"] = fat / total }
            if lean > 0 { weights["leanMassIndex"] = lean / total }
            if glucose > 0 { weights["bloodGlucose"] = glucose / total }
            budgetShare = total > 0 ? 1 : 0
        } else if fat + lean > 0 {
            // Reserve glucose's existing normalized share, then split the rest.
            let glucoseShare = glucose / (glucose + fat + lean)
            let remaining = 1 - glucoseShare
            if glucose > 0 { weights["bloodGlucose"] = glucoseShare }
            weights["waistToHeightRatio"] = waist * remaining
            let primary = remaining * (1 - waist)
            if fat > 0 { weights["bodyFatPercentage"] = primary * fat / (fat + lean) }
            if lean > 0 { weights["leanMassIndex"] = primary * lean / (fat + lean) }
            budgetShare = 1
        } else {
            // No primary tissue observation. The domain itself must shrink,
            // otherwise normalizing the local weights would undo the cap.
            let waistShare = waist * (1 - glucose)
            budgetShare = glucose + waistShare
            weights["waistToHeightRatio"] = waistShare / budgetShare
            if glucose > 0 { weights["bloodGlucose"] = glucose / budgetShare }
        }
        metricWeights = weights
    }
}
