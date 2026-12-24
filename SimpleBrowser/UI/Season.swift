import Foundation

/// The winter on the start page (same rules as the PC, `ui/src/season.ts`): when it is and what
/// it greets with. It comes back every year on its own.
enum Season {
    /// 1 December to 6 January.
    static func inWinter(_ d: Date, _ cal: Calendar = .current) -> Bool {
        let month = cal.component(.month, from: d)
        return month == 12 || (month == 1 && cal.component(.day, from: d) <= 6)
    }

    /// Which Sunday of Advent a day is (1 to 4), 0 on every other day. The fourth is the last
    /// one before 25 December.
    static func advent(_ d: Date, _ cal: Calendar = .current) -> Int {
        let day = cal.component(.day, from: d)
        guard cal.component(.month, from: d) == 12, cal.component(.weekday, from: d) == 1, day <= 24 else { return 0 }
        let n = 4 - (24 - day) / 7
        return n >= 1 ? n : 0
    }

    /// [lead, word] by the time of day: Gute Nacht (until 5 and from 23), Guten Morgen …
    static func greeting(hour: Int) -> (String, String) {
        if hour < 5 || hour >= 23 { return ("Gute", "Nacht") }
        if hour < 11 { return ("Guten", "Morgen") }
        if hour < 17 { return ("Schönen", "Tag") }
        return ("Guten", "Abend")
    }

    static func winterGreeting(_ d: Date, _ cal: Calendar = .current) -> (String, String) {
        let month = cal.component(.month, from: d), day = cal.component(.day, from: d), hour = cal.component(.hour, from: d)
        if month == 12, (24...26).contains(day) { return ("Frohe", "Weihnachten") }
        if month == 1, day <= 2 { return ("Frohes neues", "Jahr") }
        if hour < 5 { return ("Gute", "Nacht") }
        if month == 12, day == 31 { return ("Guten", "Rutsch") }
        if hour >= 23 { return ("Gute", "Nacht") }
        if month == 12, day == 6 { return ("Schönen", "Nikolaustag") }
        if advent(d, cal) > 0 { return ("Schönen", "Advent") }
        if hour < 11 { return ("Guten", "Morgen") }
        if hour < 17 { return ("Schönen", "Wintertag") }
        return ("Gemütlichen", "Abend")
    }

    /// What the day is, for the line with the date; "" on plain days.
    static func winterDay(_ d: Date, _ cal: Calendar = .current) -> String {
        let day = cal.component(.day, from: d)
        if cal.component(.month, from: d) == 1 {
            return day == 1 ? "Neujahr" : day == 6 ? "Heilige Drei Könige" : ""
        }
        switch day {
        case 24: return "Heiligabend"
        case 25: return "1. Weihnachtstag"
        case 26: return "2. Weihnachtstag"
        case 31: return "Silvester"
        case 27...: return ""
        default: break
        }
        let sunday = advent(d, cal)
        if sunday > 0 { return "\(sunday). Advent" }
        if day == 6 { return "Nikolaus" }
        return day == 23 ? "Morgen ist Heiligabend" : "Noch \(24 - day) Tage bis Heiligabend"
    }
}
