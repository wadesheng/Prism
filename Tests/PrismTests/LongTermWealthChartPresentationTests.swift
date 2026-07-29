import Testing
@testable import Prism

@Suite("Long-term wealth chart presentation")
struct LongTermWealthChartPresentationTests {
    @Test("Year axis stays inside the projection and labels year with age")
    func yearAxis() {
        let years = Dictionary(
            uniqueKeysWithValues: (0...30).map {
                (2026 + $0, 40 + $0)
            }
        )
        let presentation = LongTermWealthChartAxisPresentation(
            yearToAge: years,
            currency: .cny
        )

        #expect(presentation.yearDomain == 2026...2056)
        #expect(
            presentation.yearTicks
                == [2026, 2031, 2036, 2041, 2046, 2051, 2056]
        )
        #expect(
            presentation.longTermChartYearLabel(2046)
                == "2046\n60岁"
        )
        #expect(
            LongTermWealthChartAxisPresentation
                .annualTableLabel(
                year: 2026,
                age: 40
            ) == "2026 / 40岁"
        )
        #expect(
            !LongTermWealthChartAxisPresentation
                .annualTableLabel(
                year: 2026,
                age: 40
                ).contains(",")
        )
        #expect(
            LongTermWealthChartAxisPresentation
                .annualTableMinimumWidth
                <= 480
        )
        #expect(!presentation.yearTicks.contains(0))
        #expect(!presentation.yearTicks.contains(1_000))
        #expect(!presentation.yearTicks.contains(2_000))
    }

    @Test("Amount axis uses readable Chinese units instead of scientific notation")
    func amountAxis() {
        let presentation = LongTermWealthChartAxisPresentation(
            yearToAge: [2026: 40, 2027: 41],
            currency: .cny
        )

        #expect(
            presentation.longTermChartAmountLabel(2_000_000)
                == "200万"
        )
        #expect(
            presentation.longTermChartAmountLabel(4_000_000)
                == "400万"
        )
        #expect(
            presentation.longTermChartAmountLabel(120_000_000)
                == "1.2亿"
        )
        #expect(
            presentation.longTermChartAmountLabel(-500_000)
                == "-50万"
        )
        #expect(
            !presentation.longTermChartAmountLabel(2_000_000)
                .localizedCaseInsensitiveContains("E")
        )
        #expect(presentation.amountAxisNote.contains("CNY"))
    }

    @Test("Notes explain both axes and the two wealth definitions")
    func notes() {
        #expect(
            LongTermWealthChartAxisPresentation.timeAxisNote
                .contains("年份（年龄）")
        )
        #expect(
            LongTermWealthChartAxisPresentation.seriesNote
                .contains("名义净资产未扣除通胀")
        )
        #expect(
            LongTermWealthChartAxisPresentation.seriesNote
                .contains("实际购买力已按情景通胀折算")
        )
    }
}
