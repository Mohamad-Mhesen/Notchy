import Foundation

/// UI strings in the system language (English is the fallback).
enum L {
    static let lang: String = {
        let first = Locale.preferredLanguages.first ?? "en"
        for code in ["ar", "he"] where first.hasPrefix(code) { return code }
        return "en"
    }()

    static func t(_ key: String) -> String {
        table[key]?[lang] ?? table[key]?["en"] ?? key
    }

    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }

    private static let table: [String: [String: String]] = [
        "loginItem": [
            "en": "Open at Login",
            "ar": "يشتغل مع تشغيل الجهاز",
            "he": "פתח בעת ההתחברות",
        ],
        "output": [
            "en": "Sound Output",
            "ar": "مخرج الصوت",
            "he": "פלט שמע",
        ],
        "quit": [
            "en": "Quit Notchy",
            "ar": "إنهاء Notchy",
            "he": "צא מ-Notchy",
        ],
        "nothingPlaying": [
            "en": "Play something on YouTube or Music",
            "ar": "شغّل اشي على يوتيوب أو Music",
            "he": "נגן משהו ב-YouTube או ב-Music",
        ],
        "shelfEmpty": [
            "en": "Drop files here to keep them handy",
            "ar": "اسحب ملفات لهون، وخدها منها وقت ما بدك",
            "he": "גרור לכאן קבצים כדי שיהיו בהישג יד",
        ],
        "clearShelf": [
            "en": "Clear Shelf",
            "ar": "فضّي الرف",
            "he": "נקה את המדף",
        ],
        "expiresIn": [
            "en": "Removed from the shelf in %@",
            "ar": "رح ينشال من الرف بعد %@",
            "he": "יוסר מהמדף בעוד %@",
        ],
        "timerPlaceholder": [
            "en": "mm:ss",
            "ar": "د:ث",
            "he": "דד:שש",
        ],
        "timerTapHint": [
            "en": "Click to type a time (25, 1:30, 1:00:00)",
            "ar": "اكبس لتكتب وقت (25، 1:30، 1:00:00)",
            "he": "לחץ כדי להקליד זמן (25, 1:30, 1:00:00)",
        ],
        "open": [
            "en": "Open",
            "ar": "افتح",
            "he": "פתח",
        ],
        "showInFinder": [
            "en": "Show in Finder",
            "ar": "ورجيني بالـ Finder",
            "he": "הצג ב-Finder",
        ],
        "removeFromShelf": [
            "en": "Remove from Shelf",
            "ar": "شيل من الرف",
            "he": "הסר מהמדף",
        ],
        "timerDone": [
            "en": "Done",
            "ar": "خلص",
            "he": "הסתיים",
        ],
        "minutesShort": [
            "en": "%dm",
            "ar": "%dد",
            "he": "%d ד׳",
        ],
        "hintAutomation": [
            "en": "Allow Notchy to control %@: System Settings → Privacy & Security → Automation",
            "ar": "اسمح لـ Notchy يتحكم بـ %@: System Settings ← Privacy & Security ← Automation",
            "he": "אפשר ל-Notchy לשלוט ב-%@: הגדרות המערכת ← פרטיות ואבטחה ← אוטומציה",
        ],
        "hintJS": [
            "en": "For full YouTube control turn on: %@",
            "ar": "لتحكم كامل بيوتيوب فعّل: %@",
            "he": "לשליטה מלאה ב-YouTube הפעל: %@",
        ],
    ]
}
