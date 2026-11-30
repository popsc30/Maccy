import SwiftUI
import Defaults
import Settings

struct StorageSettingsPane: View {
  @Observable
  class ViewModel {
    var saveFiles = false {
      didSet {
        Defaults.withoutPropagation {
          if saveFiles {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.files.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.files.types)
          }
        }
      }
    }

    var saveImages = false {
      didSet {
        Defaults.withoutPropagation {
          if saveImages {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.images.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.images.types)
          }
        }
      }
    }

    var saveText = false {
      didSet {
        Defaults.withoutPropagation {
          if saveText {
            Defaults[.enabledPasteboardTypes].formUnion(StorageType.text.types)
          } else {
            Defaults[.enabledPasteboardTypes].subtract(StorageType.text.types)
          }
        }
      }
    }

    private var observer: Defaults.Observation?

    init() {
      observer = Defaults.observe(.enabledPasteboardTypes) { change in
        self.saveFiles = change.newValue.isSuperset(of: StorageType.files.types)
        self.saveImages = change.newValue.isSuperset(of: StorageType.images.types)
        self.saveText = change.newValue.isSuperset(of: StorageType.text.types)
      }
    }

    isolated deinit {
      observer?.invalidate()
    }
  }

  struct SourceUsage: Identifiable {
    let source: History.Source
    let name: String
    let icon: NSImage?
    let count: Int
    let bytes: Int

    var id: History.Source { source }
  }

  @Default(.size) private var size
  @Default(.sortBy) private var sortBy

  @State private var viewModel = ViewModel()
  @State private var storageSize = Storage.shared.size
  @State private var sourceUsages: [SourceUsage] = []
  @State private var selectedSources: Set<History.Source> = []
  @State private var showClearSourcesConfirmation = false

  private let sizeFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.minimum = 1
    formatter.maximum = 999
    return formatter
  }()

  var body: some View {
    Settings.Container(contentWidth: 450) {
      Settings.Section(
        bottomDivider: true,
        label: { Text("Save", tableName: "StorageSettings") }
      ) {
        Toggle(
          isOn: $viewModel.saveFiles,
          label: { Text("Files", tableName: "StorageSettings") }
        )
        Toggle(
          isOn: $viewModel.saveImages,
          label: { Text("Images", tableName: "StorageSettings") }
        )
        Toggle(
          isOn: $viewModel.saveText,
          label: { Text("Text", tableName: "StorageSettings") }
        )
        Text("SaveDescription", tableName: "StorageSettings")
          .controlSize(.small)
          .foregroundStyle(.gray)
      }

      Settings.Section(label: { Text("Size", tableName: "StorageSettings") }) {
        HStack {
          TextField("", value: $size, formatter: sizeFormatter)
            .frame(width: 80)
            .help(Text("SizeTooltip", tableName: "StorageSettings"))
            .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
          Stepper("", value: $size, in: 1...999)
            .labelsHidden()
            .accessibilityLabel(Text("Size", tableName: "StorageSettings"))
          Text(storageSize)
            .controlSize(.small)
            .foregroundStyle(.gray)
            .help(Text("CurrentSizeTooltip", tableName: "StorageSettings"))
            .onAppear {
              storageSize = Storage.shared.size
            }
        }
      }

      Settings.Section(label: { Text("SortBy", tableName: "StorageSettings") }) {
        Picker("", selection: $sortBy) {
          ForEach(Sorter.By.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .frame(width: 160, alignment: .leading)
        .help(Text("SortByTooltip", tableName: "StorageSettings"))
        .accessibilityLabel(Text("SortBy", tableName: "StorageSettings"))
      }

      Settings.Section(label: { Text("ClearByApplication", tableName: "StorageSettings") }) {
        VStack(alignment: .leading) {
          List(sourceUsages) { usage in
            Toggle(isOn: selectionBinding(usage.source)) {
              HStack {
                if let icon = usage.icon {
                  Image(nsImage: icon)
                    .resizable()
                    .frame(width: 16, height: 16)
                }
                Text(usage.name)
                  .lineLimit(1)
                Spacer()
                Text(usageDescription(usage))
                  .foregroundStyle(.secondary)
                  .monospacedDigit()
              }
            }
          }
          .frame(height: 180)
          .overlay {
            if sourceUsages.isEmpty {
              Text("NoUnpinnedItems", tableName: "StorageSettings")
                .foregroundStyle(.secondary)
            }
          }

          HStack {
            Button {
              showClearSourcesConfirmation = true
            } label: {
              Text("ClearSelected", tableName: "StorageSettings")
            }
            .disabled(selectedSources.isEmpty)
            Text("ClearByApplicationDescription", tableName: "StorageSettings")
              .controlSize(.small)
              .foregroundStyle(.gray)
          }
        }
        .onAppear(perform: loadSourceUsages)
        .confirmationDialog(
          String(format: localized("ClearSelectedAlert"), selectedItemsCount),
          isPresented: $showClearSourcesConfirmation
        ) {
          Button(localized("ClearSelectedConfirm"), role: .destructive) {
            History.shared.clear(sources: selectedSources)
            loadSourceUsages()
            storageSize = Storage.shared.size
          }
        }
      }
    }
  }

  private var selectedItemsCount: Int {
    sourceUsages.filter { selectedSources.contains($0.source) }.reduce(0) { $0 + $1.count }
  }

  private func selectionBinding(_ source: History.Source) -> Binding<Bool> {
    Binding(
      get: { selectedSources.contains(source) },
      set: { isSelected in
        if isSelected {
          selectedSources.insert(source)
        } else {
          selectedSources.remove(source)
        }
      }
    )
  }

  private func loadSourceUsages() {
    sourceUsages = History.shared.unpinnedItemsBySource
      .map { source, items in
        let appURL = source.application.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        var name = appURL.map { NSWorkspace.shared.applicationName(url: $0) }
          ?? source.application
          ?? localized("UnknownApplication")
        if source.fromPanel {
          name = String(format: localized("FromPanel"), name)
        }

        return SourceUsage(
          source: source,
          name: name,
          icon: appURL.map { NSWorkspace.shared.icon(forFile: $0.path) },
          count: items.count,
          bytes: items.reduce(0) { total, item in
            total + item.item.contents.reduce(0) { $0 + ($1.value?.count ?? 0) }
          }
        )
      }
      .sorted { $0.bytes > $1.bytes }
    selectedSources.formIntersection(sourceUsages.map(\.source))
  }

  private func usageDescription(_ usage: SourceUsage) -> String {
    let size = ByteCountFormatter.string(fromByteCount: Int64(usage.bytes), countStyle: .file)
    return String(format: localized("SourceUsage"), usage.count, size)
  }

  private func localized(_ key: String) -> String {
    NSLocalizedString(key, tableName: "StorageSettings", comment: "")
  }
}

#Preview {
  StorageSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
