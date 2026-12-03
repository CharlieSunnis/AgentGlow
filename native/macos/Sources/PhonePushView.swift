import SwiftUI

struct PhonePushView: View {
    @ObservedObject var notifier: NativePhoneNotifier
    @ObservedObject var quiet: QuietModeController
    @ObservedObject var l10n: L10n = L10n.shared
    let onBack: () -> Void

    var body: some View {
        let _ = l10n.preference

        VStack(alignment: .leading, spacing: 10) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    statusAndTestCard
                    triggerRulesCard
                    statesCard
                    quietHoursCard
                    advancedWebhookCard
                    footnoteBar
                }
            }
            .frame(maxHeight: 540)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.caption2.weight(.semibold))
                    Text(L10n.tr("返回", "Back"))
                        .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: nil)

            Spacer()

            Text(L10n.tr("手机推送与勿扰", "Phone Push & Quiet"))
                .font(.subheadline.weight(.semibold))

            Spacer()

            Button(action: {
                notifier.clearAllManagedReminders(showFeedback: true)
            }) {
                Text(L10n.tr("清理列表", "Clean"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(notifier.authState == .authorized ? .primary : .tertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .liquidGlassPill(tint: nil)
            .disabled(notifier.authState != .authorized)
        }
    }

    private var statusAndTestCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.14), Color(white: 0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 38, height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )

                    Image(systemName: "applewatch.and.arrow.forward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(statusTint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("iCloud 原生提醒推送", "iCloud Reminders Push"))
                        .font(.callout.weight(.semibold))
                    Text(syncSubtitle)
                        .font(.caption2)
                        .foregroundStyle(statusSubtitleColor)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { notifier.enabled },
                    set: { notifier.setEnabledWithAuthorization($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Divider().opacity(0.18)

            HStack(spacing: 8) {
                if notifier.authState == .denied {
                    Button(action: {
                        notifier.openRemindersPrivacySettings()
                    }) {
                        Label(L10n.tr("前往系统设置授权", "Open Privacy Settings"), systemImage: "gearshape")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: .orange)
                } else {
                    Button(action: {
                        notifier.sendTestPush()
                    }) {
                        Label(
                            notifier.isBusy
                                ? L10n.tr("正在同步至 iCloud...", "Syncing to iCloud...")
                                : L10n.tr("测试原生推送到手机（10 秒后响铃）", "Send Native Test Push (~10s)"),
                            systemImage: "bell.badge.fill"
                        )
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: .accentColor)
                    .disabled(notifier.isBusy)
                }
            }

            if notifier.authState == .authorized && !notifier.isICloudBacked {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(L10n.tr(
                        "未检测到 iCloud 提醒事项账户，当前仅限本机。请在系统设置 → Apple 账户 → iCloud 中打开「提醒事项」。",
                        "No iCloud Reminders source detected. Enable iCloud Reminders in System Settings to sync to iPhone."
                    ))
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if let last = notifier.lastPushStatus {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.icloud")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Text(last)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private var triggerRulesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(L10n.tr("仅合盖或离开电脑时推送", "Only When Lid Closed or Away"), isOn: $notifier.onlyWhenAway)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider().opacity(0.18)

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("宽限延迟", "Grace Delay"))
                        .font(.callout)
                    Text(L10n.tr("期间若开盖处理则自动撤销推送", "Auto-cancels if you return in time"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach(NativePhoneNotifier.graceOptions, id: \.self) { sec in
                        let selected = notifier.graceSeconds == sec
                        Button(action: {
                            notifier.graceSeconds = sec
                        }) {
                            Text("\(sec)s")
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    selected ? Color.white.opacity(0.15) : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.05), in: Capsule())
            }
        }
        .font(.callout)
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private var statesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("触发推送的状态（自动携带项目名）", "Notify On States (Includes Project Name)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                stateChip(
                    title: L10n.tr("等待决策", "Waiting"),
                    color: Color(red: 1.00, green: 0.72, blue: 0.16),
                    isOn: $notifier.notifyWaiting
                )
                stateChip(
                    title: L10n.tr("异常", "Error"),
                    color: Color(red: 1.00, green: 0.36, blue: 0.32),
                    isOn: $notifier.notifyError
                )
                stateChip(
                    title: L10n.tr("卡住", "Stalled"),
                    color: Color(red: 1.00, green: 0.54, blue: 0.04),
                    isOn: $notifier.notifyStalled
                )
                stateChip(
                    title: L10n.tr("完成", "Done"),
                    color: Color(red: 0.22, green: 0.84, blue: 0.76),
                    isOn: $notifier.notifyDone
                )
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private var quietHoursCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button(action: {
                    notifier.showQuietHoursSection.toggle()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "moon.fill")
                            .font(.caption2)
                            .foregroundStyle(quiet.quietHoursEnabled ? .indigo : .secondary)
                        Text(L10n.tr("夜间勿扰时段", "Quiet Hours"))
                            .font(.callout.weight(.medium))
                        Text(quiet.scheduleLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(notifier.showQuietHoursSection ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Toggle("", isOn: $quiet.quietHoursEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if notifier.showQuietHoursSection {
                Divider().opacity(0.18)

                HStack(spacing: 8) {
                    hourStepper(label: L10n.tr("开始", "Start"), hour: $quiet.startHour)
                    Spacer()
                    hourStepper(label: L10n.tr("结束", "End"), hour: $quiet.endHour)
                }

                Toggle(L10n.tr("勿扰期间同时暂停物理闪灯（仍保持合盖运行）", "Also mute LED during quiet hours"), isOn: $quiet.muteLedDuringQuiet)
                    .font(.caption)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private func hourStepper(label: String, hour: Binding<Int>) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button(action: { hour.wrappedValue = (hour.wrappedValue + 23) % 24 }) {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            Text(String(format: "%02d:00", hour.wrappedValue))
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 42)
            Button(action: { hour.wrappedValue = (hour.wrappedValue + 1) % 24 }) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private var advancedWebhookCard: some View {
        let provider = notifier.detectedWebhookProvider
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button(action: {
                    notifier.showWebhookSection.toggle()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "paperplane.fill")
                            .font(.caption2)
                            .foregroundStyle(notifier.webhookEnabled ? .teal : .secondary)
                        Text(L10n.tr("进阶：Webhook / Bark", "Advanced: Webhook / Bark"))
                            .font(.callout.weight(.medium))
                        if provider != .empty {
                            Text(provider.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(provider.isValid ? .teal : .orange)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background((provider.isValid ? Color.teal : Color.orange).opacity(0.16), in: Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(notifier.showWebhookSection ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Toggle("", isOn: $notifier.webhookEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if notifier.showWebhookSection {
                Divider().opacity(0.18)

                Text(L10n.tr(
                    "粘贴 Bark / 飞书 / 企微 / 钉钉 / ntfy / Discord / Slack 或通用 Webhook 地址，自动识别协议：",
                    "Paste a Bark, Feishu, WeCom, DingTalk, ntfy, Discord, Slack, or JSON Webhook URL:"
                ))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                TextField("https://api.day.app/<key>/", text: $notifier.webhookURL)
                    .textFieldStyle(.plain)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                provider == .invalid ? Color.orange.opacity(0.5) : Color.white.opacity(0.10),
                                lineWidth: 1
                            )
                    )

                HStack(spacing: 8) {
                    Button(action: {
                        notifier.sendTestWebhook()
                    }) {
                        Label(
                            notifier.isWebhookBusy
                                ? L10n.tr("发送中...", "Sending...")
                                : L10n.tr("测试 Webhook 直推", "Test Webhook"),
                            systemImage: "bolt.horizontal.fill"
                        )
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassPill(tint: provider.isValid ? .teal : nil)
                    .disabled(!provider.isValid || notifier.isWebhookBusy)

                    if let status = notifier.lastWebhookStatus {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private func stateChip(title: String, color: Color, isOn: Binding<Bool>) -> some View {
        let active = isOn.wrappedValue
        return Button(action: {
            isOn.wrappedValue.toggle()
        }) {
            HStack(spacing: 4) {
                Circle()
                    .fill(active ? color : Color.white.opacity(0.22))
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.caption2.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                active ? color.opacity(0.16) : Color.white.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? color.opacity(0.42) : Color.white.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var footnoteBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.shield")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Text(L10n.tr(
                "仅发送状态与项目目录名摘要，绝不上传任何代码或对话原文",
                "Only status & workspace folder name are sent — never code or prompts"
            ))
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .lineLimit(2)
        }
        .padding(.horizontal, 3)
    }

    private var statusTint: Color {
        switch notifier.authState {
        case .authorized:
            return notifier.enabled ? (notifier.isICloudBacked ? Color(red: 0.16, green: 0.89, blue: 0.36) : .orange) : .secondary
        case .notDetermined:
            return .accentColor
        case .denied:
            return .orange
        }
    }

    private var statusSubtitleColor: Color {
        switch notifier.authState {
        case .authorized:
            return notifier.isICloudBacked ? .secondary : .orange
        case .notDetermined:
            return .secondary
        case .denied:
            return .orange
        }
    }

    private var syncSubtitle: String {
        switch notifier.authState {
        case .notDetermined:
            return L10n.tr("无需装第三方软件，直接通过苹果自带提醒事项推到 iPhone / Watch", "Push to iPhone & Apple Watch natively via Apple Reminders")
        case .denied:
            return L10n.tr("未获得「提醒事项」访问权限", "Reminders permission denied")
        case .authorized:
            if notifier.isICloudBacked {
                let src = notifier.syncSourceName.isEmpty ? "iCloud" : notifier.syncSourceName
                return L10n.tr("已连接 \(src) · 专用「AgentIris」列表", "Connected to \(src) · AgentIris list")
            }
            return L10n.tr("已授权（仅本机列表，建议开启 iCloud 同步）", "Authorized (local list only — enable iCloud sync)")
        }
    }
}
