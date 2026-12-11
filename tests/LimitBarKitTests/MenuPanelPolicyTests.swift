import Testing
@testable import LimitBarKit

@Suite struct MenuPanelPolicyTests {
    @Test func clickOpensAClosedPanel() { #expect(MenuPanelPolicy.click(panelVisible: false) == .open) }
    @Test func oneClickClosesAnOpenPanel() { #expect(MenuPanelPolicy.click(panelVisible: true) == .close) }
    @Test func hoverNeverOpens() { #expect(MenuPanelPolicy.opensOnHover == false) }
}
