import Foundation
import Testing
@testable import RemoteMic

@Suite("Mapping action filters")
struct MappingActionFilterTests {
    @Test func everyActionCategoryHasAVisibleFilter() {
        let visible = MappingActionFilter.visibleCases()
        #expect(visible.first == .all)
        #expect(visible.contains(.mouse))
        for category in ButtonActionCategory.allCases {
            let filter = MappingActionFilter.configuredAction(category)
            #expect(visible.contains(filter))
            #expect(filter.includes(category))
        }
        #expect(MappingActionFilter.configuredAction(nil) == .all)
    }
}
