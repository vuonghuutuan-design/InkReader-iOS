import InkReaderCore
import SwiftUI

struct ReaderSettingsSheet: View {
    let bookFormat: BookFormat
    @Binding var preferences: ReadingPreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Chủ đề màn hình OLED (iPhone 18 Pro Max)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(OLEDReaderTheme.allCases, id: \.self) { theme in
                                Button {
                                    HapticTrigger.selection(enabled: preferences.hapticsEnabled)
                                    preferences.theme = theme
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(theme.bgColor)
                                                .frame(width: 68, height: 50)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12)
                                                        .stroke(
                                                            preferences.theme == theme ? Color.accentColor : Color.secondary.opacity(0.3),
                                                            lineWidth: preferences.theme == theme ? 2.5 : 1
                                                        )
                                                )
                                            Text("Aa")
                                                .font(.headline.weight(.semibold))
                                                .foregroundStyle(theme.fgColor)
                                        }
                                        Text(theme.label)
                                            .font(.caption2)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                            .frame(width: 72)
                                            .foregroundStyle(preferences.theme == theme ? .primary : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                if bookFormat != .pdf {
                    Section("Kiểu chữ & Bố cục") {
                        Picker("Phông chữ", selection: $preferences.fontFamily) {
                            ForEach(ReaderFontFamily.allCases, id: \.self) { fam in
                                Text(fam.label).tag(fam)
                            }
                        }

                        Stepper("Cỡ chữ: \(preferences.fontSizePt) pt", value: $preferences.fontSizePt, in: 13...36)

                        VStack(alignment: .leading) {
                            HStack {
                                Text("Giãn dòng")
                                Spacer()
                                Text(String(format: "%.2f×", preferences.lineHeight))
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $preferences.lineHeight, in: 1.15...2.2, step: 0.05)
                        }

                        Picker("Độ đậm nét chữ", selection: $preferences.boldWeightBoost) {
                            Text("Thường").tag(0)
                            Text("Vừa").tag(1)
                            Text("Đậm").tag(2)
                        }
                        .pickerStyle(.segmented)

                        Picker("Căn lề", selection: $preferences.textAlignMode) {
                            ForEach(TextAlignMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Stepper("Lề ngang: \(preferences.marginHorizontalPt) pt", value: $preferences.marginHorizontalPt, in: 6...48, step: 2)
                        Stepper("Lề dọc: \(preferences.marginVerticalPt) pt", value: $preferences.marginVerticalPt, in: 6...48, step: 2)
                        Stepper("Khoảng cách đoạn: \(preferences.paragraphSpacingPt) pt", value: $preferences.paragraphSpacingPt, in: 2...28, step: 2)

                        Toggle("Tự nối dòng bị ngắt cứng", isOn: $preferences.autoJoinBrokenLines)
                    }
                } else {
                    Section("Hiển thị PDF") {
                        Picker("Khớp trang", selection: $preferences.pdfFitMode) {
                            ForEach(PdfFitMode.allCases, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Toggle("Tự cắt viền trắng (Margin Crop)", isOn: $preferences.autoCropPdfMargins)
                        Toggle("Đảo màu PDF ban đêm (OLED 1-nit)", isOn: $preferences.pdfNightInvertOnDarkTheme)
                    }
                }

                Section("Chế độ đọc & Xoay màn hình") {
                    Picker("Kiểu đọc", selection: $preferences.readingMode) {
                        ForEach(ReadingMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Chia 2 trang khi xoay ngang", isOn: $preferences.twoColumnsInLandscape)

                    Picker("Hướng màn hình", selection: $preferences.orientationLock) {
                        ForEach(OrientationLock.allCases, id: \.self) { lock in
                            Text(lock.label).tag(lock)
                        }
                    }
                }

                Section("Tiện ích đọc ban đêm & 120Hz") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Giảm chói OLED bổ sung (Dimmer)")
                            Spacer()
                            Text("\(Int(preferences.dimmerAlpha * 100))%")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $preferences.dimmerAlpha, in: 0...0.75, step: 0.05)
                    }

                    Toggle("Thước đọc tập trung (Reading Ruler)", isOn: $preferences.readingRulerEnabled)
                    Toggle("Hiện thanh tiến độ nhỏ dưới cùng", isOn: $preferences.showFooterStatus)
                    Toggle("Phản hồi rung nhẹ khi lật trang", isOn: $preferences.hapticsEnabled)
                }
            }
            .navigationTitle("Tùy chỉnh hiển thị")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
