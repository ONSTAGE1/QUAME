import SwiftUI
import RosinaDevelop

/// The right-hand adjustment panel of the Develop workspace.
struct DevelopAdjustmentPanel: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                CollapsibleSection("Histogram") {
                    HistogramView(image: develop.previewImage, photo: develop.photo)
                    DevelopToolStrip()
                }
                PanelSection("Basic", expanded: true,
                             resetIDs: (Adjustments.whiteBalance + Adjustments.basicTone + Adjustments.presence).map(\.id)) {
                    ProfilePicker()
                    ForEach(Adjustments.whiteBalance) { DescriptorSlider(descriptor: $0) }
                    ForEach(Adjustments.basicTone) { DescriptorSlider(descriptor: $0) }
                    ForEach(Adjustments.presence) { DescriptorSlider(descriptor: $0) }
                }
                PanelSection("Tone Curve") {
                    ToneCurveEditor()
                }
                HSLSection()
                MixerSection()
                GradingSection()
                PanelSection("Detail", resetIDs: Adjustments.detail.map(\.id)) {
                    ForEach(Adjustments.detail) { DescriptorSlider(descriptor: $0) }
                }
                if develop.spotTool { SpotRemovalSection() }
                PanelSection("Lens Corrections", resetIDs: Adjustments.lens.map(\.id)) {
                    if let lens = develop.photo?.lensModel {
                        Text(lens).font(.system(size: 11)).foregroundStyle(Theme.textPrimary)
                    }
                    ForEach(Adjustments.lens) { DescriptorSlider(descriptor: $0) }
                    Text("Set by eye: Rosina has no lens-profile database. Distortion straightens lines that bow out (+) or in (−); the fringe sliders line up coloured edges.")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PanelSection("Effects", resetIDs: Adjustments.optics.map(\.id)) {
                    ForEach(Adjustments.optics) { DescriptorSlider(descriptor: $0) }
                }
                CropSection()
                MaskSection()
                CalibrationSection()
            }
        }
        .background(Theme.panel)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PanelFooter {
                Button("Previous") { develop.undo() }
                    .disabled(!develop.canUndo)
                    .help("Undo the last change (⌘Z)")
                Button("Reset") { develop.resetAll() }
                    .disabled(develop.settings.isDefault)
                    .help("Remove every edit from this photograph")
            }
        }
    }
}

private struct ProfilePicker: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        HStack {
            Text("Profile")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("", selection: Binding(
                get: { develop.settings.profile },
                set: { profile in develop.update("Profile: \(profile.displayName)") { $0.profile = profile } })) {
                ForEach(ColorProfile.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }
}

private struct HSLSection: View {
    @State private var component: HSLComponent = .hue

    var body: some View {
        let ids = HSLComponent.allCases.flatMap { Adjustments.hsl($0).map(\.id) }
        PanelSection("HSL", resetIDs: ids) {
            Picker("", selection: $component) {
                ForEach(HSLComponent.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            ForEach(Adjustments.hsl(component)) { DescriptorSlider(descriptor: $0) }
        }
    }
}

private struct MixerSection: View {
    @State private var output: Primary = .red

    var body: some View {
        let ids = Primary.allCases.flatMap { Adjustments.mixer(output: $0).map(\.id) }
        PanelSection("RGB Mixer", resetIDs: ids) {
            Picker("", selection: $output) {
                ForEach(Primary.allCases, id: \.self) { Text("\($0.displayName) Output").tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            ForEach(Adjustments.mixer(output: output)) { DescriptorSlider(descriptor: $0) }
        }
    }
}

private struct GradingSection: View {
    var body: some View {
        let ids = GradingZone.allCases.flatMap { Adjustments.grading($0).map(\.id) } + [Adjustments.gradingBalance.id]
        PanelSection("Colour Grading", resetIDs: ids) {
            ForEach(GradingZone.allCases, id: \.self) { zone in
                Text(zone.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.top, 2)
                ForEach(Adjustments.grading(zone)) { DescriptorSlider(descriptor: $0) }
            }
            DescriptorSlider(descriptor: Adjustments.gradingBalance)
        }
    }
}

private struct CalibrationSection: View {
    var body: some View {
        let ids = Primary.allCases.flatMap { Adjustments.calibration($0).map(\.id) }
        PanelSection("Calibration", resetIDs: ids) {
            ForEach(Primary.allCases, id: \.self) { primary in
                ForEach(Adjustments.calibration(primary)) { DescriptorSlider(descriptor: $0) }
            }
        }
    }
}

private struct CropSection: View {
    @EnvironmentObject private var develop: DevelopViewModel
    @State private var customWidth = 3
    @State private var customHeight = 2

    private let aspects: [(id: String, name: String)] = [
        ("free", "Free"), ("original", "Original"), ("1:1", "1 : 1"), ("4:5", "4 : 5"),
        ("5:7", "5 : 7"), ("16:9", "16 : 9"),
    ]

    var body: some View {
        PanelSection("Crop & Geometry") {
            HStack {
                Toggle(isOn: $develop.isCropping) {
                    Label("Crop Tool", systemImage: "crop")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Open the crop tool (R)")
                Spacer()
                Button("Reset") { develop.resetCrop() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }

            HStack {
                Text("Aspect")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Menu(aspectTitle) {
                    ForEach(aspects, id: \.id) { aspect in
                        Button(aspect.name) { develop.setCropAspect(aspect.id) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button {
                    swapAspect()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .buttonStyle(.plain)
                .help("Swap between landscape and portrait")
            }

            HStack(spacing: 6) {
                Text("Custom")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                TextField("", value: $customWidth, format: .number).frame(width: 40)
                Text(":").foregroundStyle(Theme.textTertiary)
                TextField("", value: $customHeight, format: .number).frame(width: 40)
                Button("Apply") {
                    develop.setCropAspect("\(max(customWidth, 1)):\(max(customHeight, 1))")
                }
                .controlSize(.small)
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)

            HStack(spacing: 8) {
                iconButton("rotate.left", "Rotate left") { develop.rotate(clockwise: false) }
                iconButton("rotate.right", "Rotate right") { develop.rotate(clockwise: true) }
                iconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip horizontal") {
                    develop.update("Flip Horizontal") { $0.flipHorizontal.toggle() }
                }
                iconButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip vertical") {
                    develop.update("Flip Vertical") { $0.flipVertical.toggle() }
                }
                Spacer()
            }

            ForEach(Adjustments.geometry) { DescriptorSlider(descriptor: $0) }
        }
    }

    private var aspectTitle: String {
        aspects.first { $0.id == develop.settings.cropAspect }?.name
            ?? develop.settings.cropAspect.replacingOccurrences(of: ":", with: " : ")
    }

    private func swapAspect() {
        let parts = develop.settings.cropAspect.split(separator: ":")
        guard parts.count == 2 else { return }
        develop.setCropAspect("\(parts[1]):\(parts[0])")
    }

    private func iconButton(_ systemImage: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .frame(width: 30, height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panelRaised))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.textPrimary)
        .help(help)
    }
}

private struct MaskSection: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        PanelSection("Masks") {
            HStack {
                Menu("Add Mask") {
                    ForEach(MaskKind.allCases, id: \.self) { kind in
                        Button(kind.displayName) { develop.addMask(kind) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                Toggle("Show Overlay", isOn: $develop.showMaskOverlay)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 10))
            }

            if develop.settings.masks.isEmpty {
                Text("Masks apply adjustments to part of the photograph.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }

            ForEach(develop.settings.masks) { mask in
                HStack(spacing: 6) {
                    Button {
                        develop.updateMask(mask.id, label: mask.isEnabled ? "Disable Mask" : "Enable Mask") {
                            $0.isEnabled.toggle()
                        }
                    } label: {
                        Image(systemName: mask.isEnabled ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.plain)
                    Text(mask.name)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        develop.removeMask(mask.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("Delete mask")
                }
                .font(.system(size: 11))
                .foregroundStyle(develop.selectedMaskID == mask.id ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(develop.selectedMaskID == mask.id ? Theme.selection : Theme.panelRaised))
                .contentShape(Rectangle())
                .onTapGesture {
                    develop.selectedMaskID = develop.selectedMaskID == mask.id ? nil : mask.id
                }
            }

            if let mask = develop.selectedMask {
                MaskEditor(mask: mask)
            }
        }
    }
}

private struct MaskEditor: View {
    @EnvironmentObject private var develop: DevelopViewModel
    let mask: Mask

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Invert", isOn: Binding(
                get: { mask.isInverted },
                set: { value in develop.updateMask(mask.id, label: "Invert Mask") { $0.isInverted = value } }))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11))

            if mask.kind == .subject || mask.kind == .background || mask.kind == .people {
                Text("Detected on this Mac. Nothing is sent anywhere.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }

            ForEach(mask.kind.parameters, id: \.key) { parameter in
                AdjustmentSlider(title: parameter.name, range: parameter.range,
                                 defaultValue: parameter.defaultValue,
                                 fractionDigits: parameter.range.upperBound > 10 ? 0 : 2,
                                 value: develop.maskParameterBinding(mask.id, parameter),
                                 onCommit: { develop.commit("Mask \(parameter.name)") })
            }

            if mask.kind == .brush {
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { develop.maskPaint == MaskPaintTarget(maskID: mask.id, erase: false) },
                        set: { develop.maskPaint = $0 ? MaskPaintTarget(maskID: mask.id, erase: false) : nil })) {
                        Label("Paint", systemImage: "paintbrush.pointed")
                    }
                    Toggle(isOn: Binding(
                        get: { develop.maskPaint == MaskPaintTarget(maskID: mask.id, erase: true) },
                        set: { develop.maskPaint = $0 ? MaskPaintTarget(maskID: mask.id, erase: true) : nil })) {
                        Label("Erase", systemImage: "eraser")
                    }
                }
                .toggleStyle(.button)
                .controlSize(.small)
                AdjustmentSlider(title: "Brush Size", range: 0.3...8, defaultValue: 1.5, fractionDigits: 1,
                                 value: Binding(get: { develop.brushRadius * 100 }, set: { develop.brushRadius = $0 / 100 }),
                                 onCommit: {})
                Text("\(mask.strokes.count) painted, \(mask.eraseStrokes.count) erased. While painting, the whole photograph is shown uncropped.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Adjustments inside the mask")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 4)
            ForEach(Adjustments.local) { descriptor in
                AdjustmentSlider(title: descriptor.name, range: descriptor.range,
                                 defaultValue: descriptor.defaultValue, fractionDigits: descriptor.fractionDigits,
                                 value: develop.maskAdjustmentBinding(mask.id, descriptor),
                                 onCommit: { develop.commit("Mask \(descriptor.name)") })
            }
        }
        .padding(.top, 4)
    }
}

/// Left-hand panel: navigator and editing history. Click any history step
/// to return to it.
struct HistoryPanel: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        SidePanel {
            CollapsibleSection("Navigator", edge: .leading) {
                NavigatorView(image: develop.previewImage)
            }
            CollapsibleSection("Snapshots", edge: .leading, accessory: {
                Button {
                    develop.createSnapshot(named: "")
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help("Save the current settings as a snapshot")
            }, content: {
                if develop.snapshots.isEmpty {
                    Text("Use + to save the current look, and click it later to return to it.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(develop.snapshots) { snapshot in
                    Text(snapshot.name)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .contentShape(Rectangle())
                        .onTapGesture { develop.applySnapshot(snapshot) }
                        .contextMenu {
                            Button("Apply") { develop.applySnapshot(snapshot) }
                            Button("Delete Snapshot") { develop.deleteSnapshot(snapshot) }
                        }
                        .help("Click to return to this snapshot (it becomes a history step)")
                }
            })
            CollapsibleSection("History", edge: .leading) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(develop.history.steps.enumerated()).reversed(), id: \.element.id) { index, step in
                        let isCurrent = index == develop.history.currentIndex
                        let isUndone = index > develop.history.currentIndex
                        Text(step.label)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .foregroundStyle(isCurrent ? Theme.accent : (isUndone ? Theme.textTertiary : Theme.textPrimary))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .frame(height: 20)
                            .background(Rectangle().fill(isCurrent ? Theme.selection : Color.clear))
                            .contentShape(Rectangle())
                            .onTapGesture { develop.jump(to: index) }
                    }
                }
            }
        } footer: {
            PanelFooter {
                Button("Undo") { develop.undo() }
                    .disabled(!develop.canUndo)
                    .help("Undo (⌘Z)")
                Button("Redo") { develop.redo() }
                    .disabled(!develop.canRedo)
                    .help("Redo (⇧⌘Z)")
            }
        }
    }
}

/// Tool icons under the histogram: crop, masks, before/after.
private struct DevelopToolStrip: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        HStack(spacing: 18) {
            tool("crop", "Crop & Straighten (R)", isOn: develop.isCropping) { develop.isCropping.toggle() }
            tool("circle.lefthalf.filled", "Show Mask Overlay", isOn: develop.showMaskOverlay) {
                develop.showMaskOverlay.toggle()
            }
            tool("bandage", "Spot Removal (Q)", isOn: develop.spotTool) {
                develop.spotTool.toggle()
                if develop.spotTool { develop.isCropping = false; develop.maskPaint = nil }
            }
            tool("rectangle.lefthalf.inset.filled", "Before (\\)", isOn: develop.showBefore) {
                develop.showBefore.toggle()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private func tool(_ systemImage: String, _ help: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(isOn ? Theme.accent : Theme.textSecondary)
                .frame(width: 28, height: 22)
                .background(RoundedRectangle(cornerRadius: 3).fill(isOn ? Theme.selection : Color.clear))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Settings for the spot removal tool and the selected spot.
private struct SpotRemovalSection: View {
    @EnvironmentObject private var develop: DevelopViewModel

    var body: some View {
        CollapsibleSection("Spot Removal") {
            Picker("", selection: $develop.spotMode) {
                ForEach(Spot.Mode.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            AdjustmentSlider(title: "Size", range: 0.2...8, defaultValue: 1.2, fractionDigits: 1,
                             value: Binding(get: { develop.spotRadius * 100 }, set: { develop.spotRadius = $0 / 100 }),
                             onCommit: {})
            Text("Click a spot to remove it. Drag the dashed circle to choose where it copies from. Heal blends in the surrounding tone; clone copies exactly.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if let spot = develop.selectedSpot {
                Picker("", selection: Binding(get: { spot.mode }, set: { develop.setSpotMode(spot.id, $0) })) {
                    ForEach(Spot.Mode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                AdjustmentSlider(title: "Spot Size", range: 0.002...0.25, defaultValue: spot.radius, fractionDigits: 3,
                                 value: develop.spotBinding(spot.id, \.radius), onCommit: { develop.commit("Spot Size") })
                AdjustmentSlider(title: "Feather", range: 0...1, defaultValue: 0.5, fractionDigits: 2,
                                 value: develop.spotBinding(spot.id, \.feather), onCommit: { develop.commit("Spot Feather") })
                AdjustmentSlider(title: "Opacity", range: 0...1, defaultValue: 1, fractionDigits: 2,
                                 value: develop.spotBinding(spot.id, \.opacity), onCommit: { develop.commit("Spot Opacity") })
                Button("Delete Spot") { develop.deleteSpot(spot.id) }
                    .buttonStyle(RosinaButtonStyle())
            }
            if !develop.settings.spots.isEmpty {
                Button("Clear All \(develop.settings.spots.count) Spots") { develop.clearSpots() }
                    .buttonStyle(RosinaButtonStyle())
            }
        }
    }
}
