/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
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

extension Calendar {
    /// 日历显示与 EventKit 日期计算固定使用公历，避免系统日历设为农历或佛历时公历日期错位。
    static var gregorianCurrent: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        let systemCalendar = Calendar.autoupdatingCurrent
        calendar.locale = Locale.autoupdatingCurrent
        calendar.timeZone = TimeZone.autoupdatingCurrent
        calendar.firstWeekday = systemCalendar.firstWeekday
        calendar.minimumDaysInFirstWeek = systemCalendar.minimumDaysInFirstWeek
        return calendar
    }
}

extension Date.FormatStyle {
    /// 只替换日历类型，保留系统区域格式、时区与星期起始设置。
    var gregorian: Date.FormatStyle {
        var style = self
        style.calendar = Calendar.gregorianCurrent
        return style
    }
}

