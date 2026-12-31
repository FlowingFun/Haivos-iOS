import PhotosUI
import SwiftUI

struct ProfileEditor: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var draft: String?
    @State private var photo: PhotosPickerItem?
    @State private var preview: PhotoResource?
    @State private var error = ""
    @State private var saving = false
    @State private var processing = false
    @FocusState private var editing: Bool

    private var name: String { (draft ?? session.profile.name).trimmed }
    private var changed: Bool { draft != nil && name != session.profile.name.trimmed }
    private var canSave: Bool {
        !saving && !processing && (preview != nil || changed) && !(changed && name.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    PhotosPicker(selection: $photo, matching: .images) {
                        VStack(spacing: 10) {
                            Group {
                                if let preview {
                                    Image(uiImage: preview.image).resizable().scaledToFill()
                                        .frame(width: 88, height: 88).clipShape(Circle())
                                } else {
                                    AccountAvatar(size: 88)
                                }
                            }
                            .overlay { if processing { ProgressView().padding(10).background(.regularMaterial, in: Circle()) } }
                            Text("更换头像").font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(IconPress()).accessibilityLabel("更换头像")
                    nameField
                    if !error.isEmpty { Notice(error) }
                }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.vertical, 20)
                .disabled(saving)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("编辑个人资料").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .disabled(saving).accessibilityLabel("取消编辑")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: {
                        if saving { ProgressView() } else { Image(systemName: "checkmark") }
                    }
                    .disabled(!canSave).accessibilityLabel("保存个人资料")
                }
            }
        }
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(308), .large])
        .interactiveDismissDisabled(saving)
        .task {
            do { try await session.refreshProfile() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .task(id: photo) {
            guard let photo else { return }
            processing = true
            defer { if self.photo == photo { processing = false } }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self) else { throw Failure("请重新选择图片。") }
                let jpeg = try await Photo.prepare(data)
                let picture = try await Photo.avatar(jpeg)
                try Task.checkCancellation()
                preview = PhotoResource(image: picture, bytes: jpeg)
                error = ""
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private var nameField: some View {
        let stacked = type.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Text("显示名称").font(.body).fixedSize().accessibilityHidden(true)
            TextField("输入昵称", text: Binding(get: { draft ?? session.profile.name }, set: { draft = $0 }))
                .font(.body).textFieldStyle(.plain).textContentType(.nickname)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .focused($editing).submitLabel(.done).onSubmit { editing = false }
                .accessibilityLabel("显示名称").accessibilityIdentifier("profile-name")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle()).onTapGesture { editing = true }
    }

    private func save() async {
        guard canSave else { return }
        saving = true
        editing = false
        defer { saving = false }
        let api = session.api
        let profile = session.profile
        do {
            if changed {
                let submitted = name
                let result = try await api.call("/haivos/profile", ["display_name": submitted], method: "PUT")
                guard profile === session.profile else { return }
                profile.rename(result.display_name.string.or(submitted))
                draft = nil
            }
            if let preview {
                let result = try await api.call(
                    "/haivos/profile/avatar",
                    ["mime_type": "image/jpeg", "data_base64": preview.bytes.base64EncodedString()], method: "PUT")
                guard profile === session.profile else { return }
                profile.uploaded(preview.image, url: result.avatar_url.string)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
