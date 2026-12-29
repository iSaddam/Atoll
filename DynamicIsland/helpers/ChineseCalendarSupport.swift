/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Foundation

struct ChineseHoliday: Equatable {
    let name: String
    let isOffDay: Bool
}

struct ChineseCalendarDayInfo: Equatable {
    enum LabelStyle: Equatable {
        case holiday
        case festival
        case solarTerm
        case lunar
    }

    let lunarMonth: Int
    let lunarDay: Int
    let isLeapMonth: Bool
    let lunarMonthText: String
    let lunarDayText: String
    let traditionalFestival: String?
    let solarTerm: String?
    let holiday: ChineseHoliday?
    let displayText: String
    let labelStyle: LabelStyle

    var badgeText: String? {
        guard let holiday else { return nil }
        return holiday.isOffDay ? "休" : "班"
    }

    /// 供 VoiceOver 与单元格提示使用的完整说明，避免小尺寸标签丢失节日或调休信息。
    var accessibilityText: String {
        var parts = ["农历\(lunarMonthText)\(lunarDayText)"]
        if let traditionalFestival {
            parts.append(traditionalFestival)
        }
        if let solarTerm {
            parts.append("节气：\(solarTerm)")
        }
        if let holiday {
            parts.append(holiday.isOffDay ? "法定节假日：\(holiday.name)" : "调休上班：\(holiday.name)")
        }
        return parts.joined(separator: "，")
    }
}

/// 公历日期下方的农历、节气、传统节日与中国法定节假日信息。
///
/// 农历转换交给 Foundation 的中历，节气用截断 VSOP87 太阳黄经算法按需求解，
/// 并按日、按年缓存结果，避免 SwiftUI 频繁重绘时重复计算。
enum ChineseCalendarSupport {
    private final class DayInfoBox {
        let info: ChineseCalendarDayInfo

        init(info: ChineseCalendarDayInfo) {
            self.info = info
        }
    }

    private final class SolarTermTableBox {
        let terms: [Int: String]

        init(terms: [Int: String]) {
            self.terms = terms
        }
    }

    private static let dayCache: NSCache<NSString, DayInfoBox> = {
        let cache = NSCache<NSString, DayInfoBox>()
        // 月视图只需前后若干月的数据，512 条足够，避免缓存无限膨胀。
        cache.countLimit = 512
        return cache
    }()

    private static let solarTermCache: NSCache<NSString, SolarTermTableBox> = {
        let cache = NSCache<NSString, SolarTermTableBox>()
        cache.countLimit = 24
        return cache
    }()

    private static let lunarMonthNames = [
        "正月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "冬月", "腊月"
    ]

    private static let lunarDayNames = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
    ]

    static func dayInfo(
        for date: Date,
        calendar: Calendar = .gregorianCurrent
    ) -> ChineseCalendarDayInfo? {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day,
              let lunar = lunarComponents(for: date, calendar: calendar)
        else { return nil }

        let cacheKey = "\(calendar.timeZone.identifier)|\(year)-\(month)-\(day)" as NSString
        if let cached = dayCache.object(forKey: cacheKey) {
            return cached.info
        }

        let monthName = lunarMonthNames.indices.contains(lunar.month - 1)
            ? lunarMonthNames[lunar.month - 1]
            : "\(lunar.month)月"
        let lunarMonthText = lunar.isLeapMonth ? "闰\(monthName)" : monthName
        let lunarDayText = lunarDayNames.indices.contains(lunar.day - 1)
            ? lunarDayNames[lunar.day - 1]
            : "\(lunar.day)"

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date)
            ?? date.addingTimeInterval(86_400)
        let tomorrowLunar = lunarComponents(for: tomorrow, calendar: calendar)
        let isNewYearsEve = lunar.month == 12
            && tomorrowLunar?.month == 1
            && tomorrowLunar?.day == 1
        let festival = traditionalFestival(
            month: lunar.month,
            day: lunar.day,
            isLeapMonth: lunar.isLeapMonth,
            isNewYearsEve: isNewYearsEve
        )

        let dateKey = String(format: "%04d-%02d-%02d", year, month, day)
        let holiday = ChineseHolidayData.byDate[dateKey]
        let isHolidayPeriodStart = isFirstOffDay(
            of: holiday,
            for: date,
            calendar: calendar
        )
        let solarTerm = solarTermTable(for: year, calendar: calendar)[month * 100 + day]
        let display = displayLabel(
            lunarMonthText: lunarMonthText,
            lunarDay: lunar.day,
            lunarDayText: lunarDayText,
            traditionalFestival: festival,
            solarTerm: solarTerm,
            holiday: holiday,
            isHolidayPeriodStart: isHolidayPeriodStart
        )

        let info = ChineseCalendarDayInfo(
            lunarMonth: lunar.month,
            lunarDay: lunar.day,
            isLeapMonth: lunar.isLeapMonth,
            lunarMonthText: lunarMonthText,
            lunarDayText: lunarDayText,
            traditionalFestival: festival,
            solarTerm: solarTerm,
            holiday: holiday,
            displayText: display.text,
            labelStyle: display.style
        )
        dayCache.setObject(DayInfoBox(info: info), forKey: cacheKey)
        return info
    }

    private static func lunarComponents(
        for date: Date,
        calendar: Calendar
    ) -> (month: Int, day: Int, isLeapMonth: Bool)? {
        var lunarCalendar = Calendar(identifier: .chinese)
        lunarCalendar.timeZone = calendar.timeZone
        lunarCalendar.locale = calendar.locale
        let components = lunarCalendar.dateComponents([.month, .day, .isLeapMonth], from: date)
        guard let month = components.month, let day = components.day else { return nil }
        return (month, day, components.isLeapMonth ?? false)
    }

    private static func traditionalFestival(
        month: Int,
        day: Int,
        isLeapMonth: Bool,
        isNewYearsEve: Bool
    ) -> String? {
        if isNewYearsEve { return "除夕" }
        // 农历闰月不重复传统节日，避免同一年出现两次同名节日。
        guard !isLeapMonth else { return nil }
        switch (month, day) {
        case (1, 1): return "春节"
        case (1, 15): return "元宵节"
        case (2, 2): return "龙抬头"
        case (3, 3): return "上巳节"
        case (5, 5): return "端午节"
        case (7, 7): return "七夕节"
        case (7, 15): return "中元节"
        case (8, 15): return "中秋节"
        case (9, 9): return "重阳节"
        case (10, 1): return "寒衣节"
        case (10, 15): return "下元节"
        case (12, 8): return "腊八节"
        case (12, 23): return "小年"
        case (12, 24): return "南方小年"
        default: return nil
        }
    }

    private static func displayLabel(
        lunarMonthText: String,
        lunarDay: Int,
        lunarDayText: String,
        traditionalFestival: String?,
        solarTerm: String?,
        holiday: ChineseHoliday?,
        isHolidayPeriodStart: Bool
    ) -> (text: String, style: ChineseCalendarDayInfo.LabelStyle) {
        // 仅在连续放假的首日展示节日名，后续放假日保留农历、节气与“休”标记，
        // 避免整个长假都只显示同一个节日名而丢失每日信息。
        if let holiday, holiday.isOffDay, isHolidayPeriodStart, traditionalFestival != "除夕" {
            return (shortHolidayName(holiday.name), .holiday)
        }
        if let traditionalFestival {
            return (traditionalFestival, .festival)
        }
        if let solarTerm {
            return (solarTerm, .solarTerm)
        }
        if lunarDay == 1 {
            return (lunarMonthText, .lunar)
        }
        return (lunarDayText, .lunar)
    }

    private static func isFirstOffDay(
        of holiday: ChineseHoliday?,
        for date: Date,
        calendar: Calendar
    ) -> Bool {
        guard let holiday, holiday.isOffDay else { return false }
        guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { return true }
        let components = calendar.dateComponents([.year, .month, .day], from: previous)
        guard let year = components.year, let month = components.month, let day = components.day else {
            return true
        }
        let key = String(format: "%04d-%02d-%02d", year, month, day)
        guard let previousHoliday = ChineseHolidayData.byDate[key] else { return true }
        return !(previousHoliday.isOffDay && previousHoliday.name == holiday.name)
    }

    private static func shortHolidayName(_ name: String) -> String {
        switch name {
        case "国庆节、中秋节": return "国庆中秋"
        case "国庆节": return "国庆"
        case "中秋节": return "中秋"
        case "端午节": return "端午"
        case "清明节": return "清明"
        default: return name
        }
    }

    // MARK: - 二十四节气

    private static let solarTermNames = [
        "春分", "清明", "谷雨", "立夏", "小满", "芒种",
        "夏至", "小暑", "大暑", "立秋", "处暑", "白露",
        "秋分", "寒露", "霜降", "立冬", "小雪", "大雪",
        "冬至", "小寒", "大寒", "立春", "雨水", "惊蛰"
    ]

    private static let solarTermGuesses: [(month: Int, day: Int)] = [
        (3, 20), (4, 4), (4, 20), (5, 5), (5, 21), (6, 5),
        (6, 21), (7, 7), (7, 23), (8, 7), (8, 23), (9, 7),
        (9, 23), (10, 8), (10, 23), (11, 7), (11, 22), (12, 7),
        (12, 21), (1, 5), (1, 20), (2, 4), (2, 19), (3, 5)
    ]

    private static func solarTermTable(for year: Int, calendar: Calendar) -> [Int: String] {
        let cacheKey = "\(calendar.timeZone.identifier)|\(year)" as NSString
        if let cached = solarTermCache.object(forKey: cacheKey) {
            return cached.terms
        }

        var table: [Int: String] = [:]
        for index in solarTermNames.indices {
            let guess = solarTermGuesses[index]
            let targetLongitude = Double(index * 15)
            var julianDay = julianDay(
                year: year,
                month: guess.month,
                day: Double(guess.day)
            )
            for _ in 0..<6 {
                let difference = wrap180(
                    targetLongitude - apparentSolarLongitude(julianDay: julianDay)
                )
                if abs(difference) < 0.0000001 { break }
                let epsilon = 0.0001
                let derivative = wrap180(
                    apparentSolarLongitude(julianDay: julianDay + epsilon)
                        - apparentSolarLongitude(julianDay: julianDay - epsilon)
                ) / (2 * epsilon)
                guard derivative != 0 else { break }
                julianDay += difference / derivative
            }

            let approximateYear = Double(year) + (Double(guess.month) - 0.5) / 12
            let utcJulianDay = julianDay - deltaT(forYear: approximateYear) / 86_400
            let date = Date(timeIntervalSince1970: (utcJulianDay - 2_440_587.5) * 86_400)
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            // 年界附近的节气只保留落在目标年份内的结果，避免公历翻年时错位。
            if components.year == year, let month = components.month, let day = components.day {
                table[month * 100 + day] = solarTermNames[index]
            }
        }

        solarTermCache.setObject(SolarTermTableBox(terms: table), forKey: cacheKey)
        return table
    }

    private static func julianDay(year: Int, month: Int, day: Double) -> Double {
        var adjustedYear = year
        var adjustedMonth = month
        if adjustedMonth <= 2 {
            adjustedYear -= 1
            adjustedMonth += 12
        }
        let century = floor(Double(adjustedYear) / 100)
        let correction = 2 - century + floor(century / 4)
        return floor(365.25 * Double(adjustedYear + 4716))
            + floor(30.6001 * Double(adjustedMonth + 1))
            + day + correction - 1524.5
    }

    private static func wrap180(_ angle: Double) -> Double {
        ((angle + 180).truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360) - 180
    }

    private static func apparentSolarLongitude(julianDay: Double) -> Double {
        let t = (julianDay - 2_451_545) / 365_250
        let s0 = seriesSum(l0, t: t)
        let s1 = seriesSum(l1, t: t)
        let s2 = seriesSum(l2, t: t)
        let s3 = seriesSum(l3, t: t)
        let s4 = seriesSum(l4, t: t)
        let s5 = seriesSum(l5, t: t)
        let longitudeRadians = (s0 + t * (s1 + t * (s2 + t * (s3 + t * (s4 + t * s5))))) / 1e8

        var longitude = longitudeRadians * 180 / Double.pi + 180
        // 从 VSOP87 力学时黄经换算到视黄经：FK5、章动与光行差。
        longitude -= 0.09033 / 3_600

        let centuries = (julianDay - 2_451_545) / 36_525
        let omega = degreesToRadians(125.04452 - 1934.136261 * centuries)
        let meanSun = degreesToRadians(280.4665 + 36_000.7698 * centuries)
        let meanMoon = degreesToRadians(218.3165 + 481_267.8813 * centuries)
        let nutation = -17.20 * sin(omega)
            - 1.32 * sin(2 * meanSun)
            - 0.23 * sin(2 * meanMoon)
            + 0.21 * sin(2 * omega)

        let days = julianDay - 2_451_545
        let meanAnomaly = degreesToRadians(357.529 + 0.98560028 * days)
        let radius = 1.00014 - 0.01671 * cos(meanAnomaly) - 0.00014 * cos(2 * meanAnomaly)
        let aberration = -20.4898 / radius

        longitude += (nutation + aberration) / 3_600
        let normalized = longitude.truncatingRemainder(dividingBy: 360)
        return normalized < 0 ? normalized + 360 : normalized
    }

    private static func degreesToRadians(_ degrees: Double) -> Double {
        degrees * Double.pi / 180
    }

    private static func seriesSum(
        _ terms: [(Double, Double, Double)],
        t: Double
    ) -> Double {
        var sum = 0.0
        for (amplitude, phase, frequency) in terms {
            sum += amplitude * cos(phase + frequency * t)
        }
        return sum
    }

    private static func deltaT(forYear year: Double) -> Double {
        if year >= 2005 && year < 2050 {
            let t = year - 2000
            return 62.92 + 0.32217 * t + 0.005589 * t * t
        }
        if year >= 1986 && year < 2005 {
            let t = year - 2000
            return 63.86 + 0.3345 * t - 0.060374 * pow(t, 2)
                + 0.0017275 * pow(t, 3) + 0.000651814 * pow(t, 4)
                + 0.00002373599 * pow(t, 5)
        }
        if year >= 1961 && year < 1986 {
            let t = year - 1975
            return 45.45 + 1.067 * t - t * t / 260 - pow(t, 3) / 718
        }
        if year >= 1941 && year < 1961 {
            let t = year - 1950
            return 29.07 + 0.407 * t - t * t / 233 + pow(t, 3) / 2_547
        }
        if year >= 1920 && year < 1941 {
            let t = year - 1920
            return 21.20 + 0.84493 * t - 0.076100 * t * t + 0.0020936 * pow(t, 3)
        }
        if year >= 1900 && year < 1920 {
            let t = year - 1900
            return -2.79 + 1.494119 * t - 0.0598939 * pow(t, 2)
                + 0.0061966 * pow(t, 3) - 0.000197 * pow(t, 4)
        }
        if year >= 2050 && year < 2150 {
            return -20 + 32 * pow((year - 1820) / 100, 2) - 0.5628 * (2150 - year)
        }
        return 69.2
    }

    // MARK: - VSOP87 地球黄经简化系数

    private static let l0: [(Double, Double, Double)] = [
        (175347045.673, 0.00000000000, 0.00000000000),
        (3341656.456, 4.66925680417, 6283.07584999140),
        (34894.275, 4.62610241759, 12566.15169998280),
        (3417.571, 2.82886579606, 3.52311834900),
        (3497.056, 2.74411800971, 5753.38488489680),
        (3135.896, 3.62767041758, 77713.77146812050),
        (2676.218, 4.41808351397, 7860.41939243920),
        (2342.687, 6.13516237631, 3930.20969621960),
        (1273.166, 2.03709655772, 529.69096509460),
        (1324.292, 0.74246356352, 11506.76976979360),
        (901.855, 2.04505443513, 26.29831979980),
        (1199.167, 1.10962944315, 1577.34354244780),
        (857.223, 3.50849156957, 398.14900340820),
        (779.786, 1.17882652114, 5223.69391980220),
        (990.250, 5.23268129594, 5884.92684658320),
        (753.141, 2.53339053818, 5507.55323866740),
        (505.264, 4.58292563052, 18849.22754997420),
        (492.379, 4.20506639861, 775.52261132400),
        (356.655, 2.91954116867, 0.06731030280),
        (284.125, 1.89869034186, 796.29800681640),
        (242.810, 0.34481140906, 5486.77784317500),
        (317.087, 5.84901952218, 11790.62908865880),
        (271.039, 0.31488607649, 10977.07880469900),
        (206.160, 4.80646606059, 2544.31441988340),
        (205.385, 1.86947813692, 5573.14280143310),
        (202.261, 2.45767795458, 6069.77675455340),
        (126.184, 1.08302630210, 20.77539549240),
        (155.516, 0.83306073807, 213.29909543800),
        (115.132, 0.64544911683, 0.98032106820),
        (102.851, 0.63599846727, 4694.00295470760),
        (101.724, 4.26679821365, 7.11354700080),
        (99.206, 6.20992940258, 2146.16541647520),
        (132.212, 3.41118275555, 2942.46342329160),
        (97.607, 0.68101272270, 155.42039943420),
        (85.128, 1.29870743025, 6275.96230299060),
        (74.651, 1.75508916159, 5088.62883976680),
        (101.895, 0.97569221824, 15720.83878487840),
        (84.711, 3.67080093025, 71430.69561812909),
        (73.547, 4.67926565481, 801.82093112380),
        (73.874, 3.50319443167, 3154.68708489560),
        (78.756, 3.03698313141, 12036.46073488820),
        (79.637, 1.80791330700, 17260.15465469040),
        (85.803, 5.98322631256, 161000.68573767410),
        (56.963, 2.78430398043, 6286.59896834040),
        (61.148, 1.81839811024, 7084.89678111520),
        (69.627, 0.83297596966, 9437.76293488700),
        (56.116, 4.38694880779, 14143.49524243060),
        (62.449, 3.97763880587, 8827.39026987480),
        (51.145, 0.28306864501, 5856.47765911540),
        (55.577, 3.47006009062, 6279.55273164240),
        (41.036, 5.36817351402, 8429.24126646660),
        (51.605, 1.33282746983, 1748.01641306700),
        (51.992, 0.18914945834, 12139.55350910680),
        (49.000, 0.48735065033, 1194.44701022460),
        (39.200, 6.16832995016, 10447.38783960440),
        (35.566, 1.77597314691, 6812.76681508600),
        (36.770, 6.04133859347, 10213.28554621100),
        (36.596, 2.56955238628, 1059.38193018920),
        (33.291, 0.59309499459, 17789.84561978500),
        (35.954, 1.70876111898, 2352.86615377180),
        (40.938, 2.39850881707, 19651.04848109800),
        (30.047, 2.73975123935, 1349.86740965880),
        (30.412, 0.44294464135, 83996.84731811189),
        (23.663, 0.48473567763, 8031.09226305840),
    ]

    private static let l1: [(Double, Double, Double)] = [
        (628331966747.491, 0.00000000000, 0.00000000000),
        (206058.863, 2.67823455584, 6283.07584999140),
        (4303.430, 2.63512650414, 12566.15169998280),
        (425.264, 1.59046980729, 3.52311834900),
        (108.977, 2.96618001993, 1577.34354244780),
        (93.478, 2.59212835365, 18849.22754997420),
        (119.261, 5.79557487799, 26.29831979980),
        (72.122, 1.13846158196, 529.69096509460),
        (67.768, 1.87472304791, 398.14900340820),
        (67.327, 4.40918235168, 5507.55323866740),
        (59.027, 2.88797038460, 5223.69391980220),
        (55.976, 2.17471680261, 155.42039943420),
        (45.407, 0.39803079805, 796.29800681640),
        (36.369, 0.46624739835, 775.52261132400),
        (28.958, 2.64707383882, 7.11354700080),
        (19.097, 1.84628332577, 5486.77784317500),
        (20.844, 5.34138275149, 0.98032106820),
        (18.508, 4.96855124577, 213.29909543800),
        (16.233, 0.03216483047, 2544.31441988340),
        (17.293, 2.99116864949, 6275.96230299060),
        (15.832, 1.43049285325, 2146.16541647520),
        (14.615, 1.20532366323, 10977.07880469900),
        (11.877, 3.25804815607, 5088.62883976680),
        (11.514, 2.07502418155, 4694.00295470760),
        (9.721, 4.23925472239, 1349.86740965880),
        (9.969, 1.30262991097, 6286.59896834040),
        (9.452, 2.69957062864, 242.72860397400),
        (12.461, 2.83432285512, 1748.01641306700),
        (11.808, 5.27379790480, 1194.44701022460),
        (8.577, 5.64475868067, 951.71840625060),
        (10.641, 0.76614199202, 553.56940284240),
        (7.576, 5.30062664886, 2352.86615377180),
    ]

    private static let l2: [(Double, Double, Double)] = [
        (52918.870, 0.00000000000, 0.00000000000),
        (8719.837, 1.07209665242, 6283.07584999140),
        (309.125, 0.86728818832, 12566.15169998280),
        (27.339, 0.05297871691, 3.52311834900),
        (16.334, 5.18826691036, 26.29831979980),
        (15.752, 3.68457889430, 155.42039943420),
        (9.541, 0.75742297675, 18849.22754997420),
        (8.937, 2.05705419118, 77713.77146812050),
        (6.952, 0.82673305410, 775.52261132400),
        (5.064, 4.66284525271, 1577.34354244780),
        (4.061, 1.03057162962, 7.11354700080),
        (3.463, 5.14074632811, 796.29800681640),
        (3.169, 6.05291851171, 5507.55323866740),
        (3.020, 1.19246506441, 242.72860397400),
        (2.886, 6.11652627155, 529.69096509460),
    ]

    private static let l3: [(Double, Double, Double)] = [
        (289.226, 5.84384198723, 6283.07584999140),
        (34.955, 0.00000000000, 0.00000000000),
        (16.819, 5.48766912348, 12566.15169998280),
        (2.962, 5.19577265202, 155.42039943420),
        (1.288, 4.72200252235, 3.52311834900),
        (0.635, 5.96925937141, 242.72860397400),
        (0.714, 5.30045809128, 18849.22754997420),
        (0.402, 3.78682982419, 553.56940284240),
    ]

    private static let l4: [(Double, Double, Double)] = [
        (114.084, 3.14159265359, 0.00000000000),
        (7.717, 4.13446589358, 6283.07584999140),
        (0.765, 3.83803776214, 12566.15169998280),
        (0.420, 0.41925861858, 155.42039943420),
    ]

    private static let l5: [(Double, Double, Double)] = [
        (0.878, 3.14159265359, 0.00000000000),
        (0.172, 2.76579069510, 6283.07584999140),
    ]
}

// MARK: - 中国法定节假日与调休

/// 数据来源：https://github.com/NateScarlet/holiday-cn（2024–2027 年国务院放假安排）。
/// 2028 年及以后未公布前不臆造数据，仍正常显示农历、节气与传统节日。
private enum ChineseHolidayData {
    static let byDate: [String: ChineseHoliday] = [
        // 2024
        "2024-01-01": ChineseHoliday(name: "元旦", isOffDay: true),
        "2024-02-04": ChineseHoliday(name: "春节", isOffDay: false),
        "2024-02-10": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-11": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-12": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-13": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-14": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-15": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-16": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-17": ChineseHoliday(name: "春节", isOffDay: true),
        "2024-02-18": ChineseHoliday(name: "春节", isOffDay: false),
        "2024-04-04": ChineseHoliday(name: "清明节", isOffDay: true),
        "2024-04-05": ChineseHoliday(name: "清明节", isOffDay: true),
        "2024-04-06": ChineseHoliday(name: "清明节", isOffDay: true),
        "2024-04-07": ChineseHoliday(name: "清明节", isOffDay: false),
        "2024-04-28": ChineseHoliday(name: "劳动节", isOffDay: false),
        "2024-05-01": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2024-05-02": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2024-05-03": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2024-05-04": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2024-05-05": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2024-05-11": ChineseHoliday(name: "劳动节", isOffDay: false),
        "2024-06-10": ChineseHoliday(name: "端午节", isOffDay: true),
        "2024-09-14": ChineseHoliday(name: "中秋节", isOffDay: false),
        "2024-09-15": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2024-09-16": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2024-09-17": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2024-09-29": ChineseHoliday(name: "国庆节", isOffDay: false),
        "2024-10-01": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-02": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-03": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-04": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-05": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-06": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-07": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2024-10-12": ChineseHoliday(name: "国庆节", isOffDay: false),
        // 2025
        "2025-01-01": ChineseHoliday(name: "元旦", isOffDay: true),
        "2025-01-26": ChineseHoliday(name: "春节", isOffDay: false),
        "2025-01-28": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-01-29": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-01-30": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-01-31": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-02-01": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-02-02": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-02-03": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-02-04": ChineseHoliday(name: "春节", isOffDay: true),
        "2025-02-08": ChineseHoliday(name: "春节", isOffDay: false),
        "2025-04-04": ChineseHoliday(name: "清明节", isOffDay: true),
        "2025-04-05": ChineseHoliday(name: "清明节", isOffDay: true),
        "2025-04-06": ChineseHoliday(name: "清明节", isOffDay: true),
        "2025-04-27": ChineseHoliday(name: "劳动节", isOffDay: false),
        "2025-05-01": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2025-05-02": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2025-05-03": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2025-05-04": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2025-05-05": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2025-05-31": ChineseHoliday(name: "端午节", isOffDay: true),
        "2025-06-01": ChineseHoliday(name: "端午节", isOffDay: true),
        "2025-06-02": ChineseHoliday(name: "端午节", isOffDay: true),
        "2025-09-28": ChineseHoliday(name: "国庆节、中秋节", isOffDay: false),
        "2025-10-01": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-02": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-03": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-04": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-05": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-06": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-07": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-08": ChineseHoliday(name: "国庆节、中秋节", isOffDay: true),
        "2025-10-11": ChineseHoliday(name: "国庆节、中秋节", isOffDay: false),
        // 2026
        "2026-01-01": ChineseHoliday(name: "元旦", isOffDay: true),
        "2026-01-02": ChineseHoliday(name: "元旦", isOffDay: true),
        "2026-01-03": ChineseHoliday(name: "元旦", isOffDay: true),
        "2026-01-04": ChineseHoliday(name: "元旦", isOffDay: false),
        "2026-02-14": ChineseHoliday(name: "春节", isOffDay: false),
        "2026-02-15": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-16": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-17": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-18": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-19": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-20": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-21": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-22": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-23": ChineseHoliday(name: "春节", isOffDay: true),
        "2026-02-28": ChineseHoliday(name: "春节", isOffDay: false),
        "2026-04-04": ChineseHoliday(name: "清明节", isOffDay: true),
        "2026-04-05": ChineseHoliday(name: "清明节", isOffDay: true),
        "2026-04-06": ChineseHoliday(name: "清明节", isOffDay: true),
        "2026-05-01": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2026-05-02": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2026-05-03": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2026-05-04": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2026-05-05": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2026-05-09": ChineseHoliday(name: "劳动节", isOffDay: false),
        "2026-06-19": ChineseHoliday(name: "端午节", isOffDay: true),
        "2026-06-20": ChineseHoliday(name: "端午节", isOffDay: true),
        "2026-06-21": ChineseHoliday(name: "端午节", isOffDay: true),
        "2026-09-20": ChineseHoliday(name: "国庆节", isOffDay: false),
        "2026-09-25": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2026-09-26": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2026-09-27": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2026-10-01": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-02": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-03": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-04": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-05": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-06": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-07": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2026-10-10": ChineseHoliday(name: "国庆节", isOffDay: false),
        // 2027
        "2027-01-01": ChineseHoliday(name: "元旦", isOffDay: true),
        "2027-01-02": ChineseHoliday(name: "元旦", isOffDay: true),
        "2027-01-03": ChineseHoliday(name: "元旦", isOffDay: true),
        "2027-01-31": ChineseHoliday(name: "春节", isOffDay: false),
        "2027-02-05": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-06": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-07": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-08": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-09": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-10": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-11": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-12": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-13": ChineseHoliday(name: "春节", isOffDay: true),
        "2027-02-14": ChineseHoliday(name: "春节", isOffDay: false),
        "2027-04-03": ChineseHoliday(name: "清明节", isOffDay: true),
        "2027-04-04": ChineseHoliday(name: "清明节", isOffDay: true),
        "2027-04-05": ChineseHoliday(name: "清明节", isOffDay: true),
        "2027-05-01": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2027-05-02": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2027-05-03": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2027-05-04": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2027-05-05": ChineseHoliday(name: "劳动节", isOffDay: true),
        "2027-05-08": ChineseHoliday(name: "劳动节", isOffDay: false),
        "2027-06-09": ChineseHoliday(name: "端午节", isOffDay: true),
        "2027-09-15": ChineseHoliday(name: "中秋节", isOffDay: true),
        "2027-09-26": ChineseHoliday(name: "国庆节", isOffDay: false),
        "2027-10-01": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-02": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-03": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-04": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-05": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-06": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-07": ChineseHoliday(name: "国庆节", isOffDay: true),
        "2027-10-09": ChineseHoliday(name: "国庆节", isOffDay: false),
    ]
}
