import Foundation

/// "Spruch des Tages" on the start page (setting `quotes`, off by default). The texts come from
/// the PC (`ui/src/quotes.ts`, `ui/src/season.ts`); nothing is fetched.
enum Quotes {
    static let all: [String] = [
        "Niemand kommt, um dich zu retten. Und genau das ist die gute Nachricht: Du kannst es selbst.",
        "Der Schmerz von heute ist die Stärke von morgen.",
        "Du bist nicht so weit gekommen, um jetzt aufzuhören.",
        "Disziplin heißt, dein Versprechen zu halten, auch wenn das Gefühl längst weg ist.",
        "Jeder Tag, an dem du nicht aufgibst, ist ein Tag, an dem du gewinnst.",
        "Dein größter Gegner ist die Version von dir, die gestern aufgehört hat.",
        "Es wird nicht leichter. Du wirst stärker.",
        "Die Welt schuldet dir nichts. Aber du schuldest dir alles.",
        "Wachstum fühlt sich am Anfang immer wie Unbequemlichkeit an.",
        "Fall hin, so oft du musst. Aber steh einmal mehr auf.",
        "Niemand sieht die Nächte, in denen du nicht aufgegeben hast. Aber sie formen dich.",
        "Motivation bringt dich zum Start. Gewohnheit bringt dich ins Ziel.",
        "Den Anfang kannst du nicht ändern. Das Ende schreibst du ab heute.",
        "Vergleich dich nicht mit anderen. Vergleich dich mit dem, der du gestern warst.",
        "Die Berge, die du heute versetzt, waren gestern noch deine Ausreden.",
        "Stärke kommt nicht aus dem, was du kannst, sondern aus dem, was du überwindest.",
        "Was dich nicht herausfordert, verändert dich nicht.",
        "Du hast schon jeden schlechten Tag überlebt, den du je hattest.",
        "Warte nicht auf den perfekten Moment. Nimm den Moment und mach ihn perfekt.",
        "Ruh dich aus, wenn du musst. Aber gib nicht auf.",
        "Wer sein Warum kennt, erträgt fast jedes Wie.",
        "Die Person, die du in einem Jahr bist, wird dir für heute danken.",
        "Träume funktionieren nur, wenn du es tust.",
        "Erfolg ist die Summe kleiner Schritte, die du jeden Tag wiederholst.",
        "Unter Druck entstehen Diamanten.",
        "Du bist nicht dein Fehler. Du bist das, was du danach daraus machst.",
        "Eines Tages wirst du dankbar sein, dass du nicht aufgegeben hast.",
        "Hör auf zu warten, dass es leichter wird. Fang an, besser zu werden.",
        "Der beste Zeitpunkt war gestern. Der zweitbeste ist jetzt.",
        "Grenzen gibt es nur so lange, bis du sie überschreitest.",
        "Sei stolz auf jeden Schritt, auch wenn er klein ist. Er führt nach vorn.",
        "Dein Weg muss für niemanden Sinn ergeben außer für dich.",
        "Was du heute tust, entscheidet, wer du morgen bist.",
        "Glaub an dich, auch an den Tagen, an denen es sonst keiner tut.",
        "Langsamer Fortschritt ist immer noch Fortschritt.",
        "Die dunkelste Stunde ist die vor dem Sonnenaufgang.",
        "Du trägst mehr Kraft in dir, als du je gebraucht hast.",
        "Hinfallen gehört zum Weg. Liegenbleiben nicht.",
        "Am Ende bereust du nicht, was du versucht hast, sondern was du nie gewagt hast.",
        "Du musst nicht wissen, wohin der Weg führt, um den ersten Schritt zu machen.",
        "Wie kann ich dem Wind die Schuld am Chaos geben, wenn ich selbst das Fenster geöffnet habe?",
        "Auch der Mond hat Phasen, in denen man ihn kaum sieht. Er ist trotzdem da.",
        "Langsam ist auch eine Geschwindigkeit.",
        "Ein Stern muss nicht wissen, dass jemand ihn anschaut, um zu leuchten.",
        "Ich bin nicht faul, ich bin im Energiesparmodus.",
        "Liebe ist, wenn jemand deinen Namen anders ausspricht als alle anderen.",
        "Die Sonne geht jeden Morgen wieder auf, egal wie die Nacht war.",
        "Ordnung ist das halbe Leben. Ich lebe in der anderen Hälfte.",
        "Zwischen zwei Herzschlägen passt eine ganze Welt.",
        "Hoffnung ist das Licht, das man anmacht, bevor man den Schalter findet.",
        "Auch Umwege kennen die Landschaft.",
        "Ich folge meinem Herzen. Leider hat es keinen Orientierungssinn.",
        "Am Ende zählt nicht, wie viel Zeit wir hatten, sondern mit wem wir sie geteilt haben.",
        "Wenn du dich verloren fühlst: Auch Sterne sieht man nur im Dunkeln.",
        "Die Liebe wohnt in den kleinen Dingen: dem letzten Stück, das jemand für dich aufhebt.",
        "Der Frühling kommt immer. Auch nach dem längsten Winter.",
        "Manche Türen gehen nur von innen auf.",
        "Mein WLAN und ich haben heute eine stabile Verbindung. Das ist mehr als manche Beziehung.",
        "Deine Geschichte ist noch nicht fertig. Das hier ist nur ein Kapitel.",
        "Wer im Regen tanzt, wartet nicht mehr auf die Sonne.",
    ]

    /// One for each day from 1 December to 6 January.
    static let winter: [String] = [
        "Das Jahr darf jetzt langsamer gehen. Du auch.",
        "Kalte Hände, warmes Herz. Handschuhe helfen trotzdem.",
        "Schnee macht die Welt leise, damit man sich selbst wieder hört.",
        "Wer Plätzchen backt, darf auch den Teig probieren. Das ist Gesetz.",
        "Stell heute Abend die Stiefel raus. Man weiß ja nie.",
        "Der Nikolaus sieht alles. Nur deinen Browserverlauf nicht, der bleibt hier.",
        "Jede Kerze macht den Winter ein bisschen kleiner.",
        "Die schönsten Geschenke passen in keinen Karton.",
        "Im Winter sammelt der Baum Kraft, ohne dass es jemand sieht.",
        "Kakao löst keine Probleme. Er macht sie nur wärmer.",
        "Zeit ist das einzige Geschenk, das niemand umtauscht.",
        "Wer im Dunkeln ein Licht anmacht, macht es nie nur für sich an.",
        "Keine Schneeflocke gleicht der anderen. Du passt gut dazu.",
        "Geduld ist ein Adventskalender, bei dem man wirklich nur ein Türchen aufmacht.",
        "Der Winter fragt nicht, ob du bereit bist. Eine Decke hilft.",
        "Nach Hause kommen ist das älteste Weihnachtslied.",
        "Spuren im Schnee zeigen, woher du kommst. Wohin du gehst, entscheidest du.",
        "Ein ruhiger Abend ist auch ein Erfolg.",
        "Das Beste am Winter ist manchmal der Mensch am anderen Ende der Decke.",
        "Geschenke kauft man auf den letzten Drücker. Zuneigung nicht.",
        "Nach der längsten Nacht des Jahres wird es jeden Tag ein bisschen heller.",
        "Eine einzelne Flocke ist leise. Zusammen machen sie die Welt weiß.",
        "Morgen ist es so weit. Heute reicht ein Lebkuchen.",
        "Heute muss nichts perfekt sein. Nur warm.",
        "Das schönste Licht heute sitzt nicht am Baum, sondern drumherum.",
        "Reste schmecken heute am besten. Und Ruhe auch.",
        "Zwischen den Jahren darf die Zeit kurz stehen bleiben.",
        "Welcher Wochentag ist heute? Genau. Genieß es.",
        "Nimm aus diesem Jahr nur mit, was du auch tragen willst.",
        "Du hast in diesem Jahr mehr geschafft, als auf der Liste stand.",
        "Lass das Alte laut gehen und das Neue leise anfangen.",
        "Seite eins. Schreib nicht gleich alles voll.",
        "Gute Vorsätze müssen nicht groß sein. Sie müssen nur wiederkommen.",
        "Das neue Jahr kennt dich noch nicht. Überrasch es.",
        "Auch im Januar zählt ein kleiner Schritt als Schritt.",
        "Die Tage werden länger. Bald merkst du es auch.",
        "Der Baum darf gehen. Das Warme darf bleiben.",
    ]

    /// Days since 1970 in local time: the quote changes at local midnight.
    static func dayNumber(_ d: Date, _ cal: Calendar = .current) -> Int {
        Int(floor((d.timeIntervalSince1970 + Double(cal.timeZone.secondsFromGMT(for: d))) / 86_400))
    }

    /// A fixed odd stride walks through all quotes before one repeats (same order as the PC).
    static func index(day: Int, count: Int = all.count) -> Int {
        guard count > 0 else { return 0 }
        return ((day * 37) % count + count) % count
    }

    /// The quote of the day; in winter one of its own.
    static func of(_ d: Date, winterOn: Bool, _ cal: Calendar = .current) -> String {
        if winterOn, Season.inWinter(d, cal) {
            let day = cal.component(.day, from: d)
            return winter[cal.component(.month, from: d) == 12 ? day - 1 : 30 + day]
        }
        return all[index(day: dayNumber(d, cal))]
    }
}
