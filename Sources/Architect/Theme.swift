import SwiftUI

enum Theme {
    static let bg = Color(hex: 0x0D1117)
    static let card = Color(hex: 0x161B22)
    static let line = Color(hex: 0x21262D)       // borders and selected rows
    static let secondary = Color(hex: 0x8B949E)
    static let primary = Color(hex: 0xE6E8EC)
    static let terminalText = Color(hex: 0xC9CED8)
    static let accent = Color(hex: 0xF0A53A)
    static let green = Color(hex: 0x5FD08A)
    static let blue = Color(hex: 0x6AA9FF)
    static let error = Color(hex: 0xFF9A8A)
    static let window = Color(hex: 0x090C11)     // behind the panels: sidebar, header, gaps
    static let inset = Color(hex: 0x0A0D12)      // text fields and logs
    static let selected = Color(hex: 0x262C36)
    static let hover = Color.white.opacity(0.05)
    static let barHeight: CGFloat = 34           // top row, centered on the window buttons
    static let trafficLights: CGFloat = 68       // room for the window buttons when the sidebar is hidden
    static let focus = Color(hex: 0x4A5360)      // border of the focused panel or field
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
