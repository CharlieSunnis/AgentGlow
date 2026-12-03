import SwiftUI

/// Unified "Alerts & Quiet" settings panel:
/// Merges iCloud native phone push, optional Webhook/Bark, macOS background banners,
/// subtle ambient sound cues, unified trigger states, and Quiet Hours / 30m Snooze.
struct PhonePushView: View {
    @ObservedObject var notifier: NativePhoneNotifier
    @ObservedObject var desktopAlerts: DesktopAlertController
    @ObservedObject var quiet: QuietModeController
    @ObservedObject var l10n: L10n = L10n.shared
    let onBack: () -> Void

    var body: some View {
        let _ = l10n.preference
        let needsScroll = notifier.showWebhookSection
            || notifier.showQuietHoursSection
            || desktopAlerts.soundEnabled
            || desktopAlerts.bannerEnabled
            || (notifier.authState == .authorized && !notifier.isICloudBacked)

        VStack(alignment: .leading, spacing: 9) {
            headerBar

            if needsScroll {
                ScrollView(.vertical, showsIndicators: false) {
                    alertsCardsStack
                        .padding(.bottom, 12)
                }
                .frame(height: 580, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .mask(SoftScrollFadeMask(bottomFade: 18))
            } else {
                alertsCardsStack
            }
        }
    }

    private var alertsCardsStack: some View {
        VStack(alignment: .leading, spacing: 9) {
            statusAndTestCard
            localDesktopAlertsCard
            unifiedStatesAndRulesCard
            quietHoursCard
            advancedWebhookCard
            footnoteBar
        }
    }

    private var headerBar: some View {
        SubPageHeaderBar(
            title: L10n.tr("通知与勿扰", "Alerts & Quiet"),
            onBack: onBack
        ) {
            Button(action: {
                notifier.clearAllManagedReminders(showFeedback: true)
            }) {
                Text(L10n.tr("清理列表", "Clean"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(notifier.authState == .authorized ? .primary : .tertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
            }
            .buttonStyle(TactileButtonStyle(pressScale: 0.95))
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
                    Text(L10n.tr("iCloud 原生手机推送", "iCloud Phone Push"))
                        .font(.callout.weight(.semibold))
                    Text(syncSubtitle)
                        .font(.system(size: 11))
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
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(L10n.tr(
                        "未检测到 iCloud 提醒事项账户，当前仅限本机。请在系统设置 → Apple 账户 → iCloud 中打开「提醒事项」。",
                        "No iCloud Reminders source detected. Enable iCloud Reminders in System Settings to sync to iPhone."
                    ))
                    .font(.system(size: 11))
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
                        .font(.system(size: 11))
                        .foregroundStyle(.teal)
                    Text(last)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 15)
    }

    private var localDesktopAlertsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.tr("本机后台提醒（开盖适用）", "Local Desktop Alerts (Open Lid)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            // 1. Native macOS Background Banner Notifications
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.tr("原生后台横幅通知", "macOS Background Banners"))
                            .font(.callout)
                        Text(L10n.tr("点击横幅直接跳转对应 Agent 与项目窗口", "Click banner to jump straight to the project window"))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.66))
                    }
                    Spacer()
                    if desktopAlerts.bannerAuth == .denied {
                        Button(action: { desktopAlerts.openNotificationsSettings() }) {
                            Text(L10n.tr("去授权", "Allow"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(TactileButtonStyle(pressScale: 0.94))
                        .liquidGlassPill(tint: .orange)
                    } else {
                        if desktopAlerts.bannerEnabled {
                            Button(action: { desktopAlerts.sendTestBanner() }) {
                                Text(L10n.tr("测试", "Test"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                            }
                            .buttonStyle(TactileButtonStyle(pressScale: 0.94))
                            .liquidGlassPill(tint: .accentColor)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                        Toggle("", isOn: Binding(
                            get: { desktopAlerts.bannerEnabled },
                            set: { next in
                                withAnimation(IrisMotion.disclosure) {
                                    desktopAlerts.setBannerEnabledWithAuthorization(next)
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }

                if desktopAlerts.bannerEnabled {
                    Toggle(
                        L10n.tr("仅目标软件在后台时弹出横幅", "Only when agent app is in background"),
                        isOn: $desktopAlerts.bannerOnlyWhenBackground
                    )
                    .font(.caption)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .padding(.leading, 2)
                    .transition(IrisMotion.expandReveal)
                }
            }

            Divider().opacity(0.18)

            // 2. Subtle Apple-native Ambient Sound Cues
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.tr("极简环境音效", "Subtle Ambient Sound"))
                            .font(.callout)
                        Text(L10n.tr("戴耳机 / AirPods 友好，自动遵守勿扰", "Headphone friendly, respects Quiet Hours"))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.66))
                    }
                    Spacer()
                    if desktopAlerts.soundEnabled {
                        Button(action: { desktopAlerts.playTestSound() }) {
                            Text(L10n.tr("试听", "Test"))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                        }
                        .buttonStyle(TactileButtonStyle(pressScale: 0.94))
                        .liquidGlassPill(tint: .teal)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                    Toggle("", isOn: Binding(
                        get: { desktopAlerts.soundEnabled },
                        set: { next in
                            withAnimation(IrisMotion.disclosure) {
                                desktopAlerts.soundEnabled = next
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if desktopAlerts.soundEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(L10n.tr("音量", "Volume"))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.76))
                            Slider(value: $desktopAlerts.soundVolume, in: 0.15...1.0, step: 0.05)
                                .controlSize(.mini)
                            Text("\(desktopAlerts.soundVolumePercent)%")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.76))
                                .contentTransition(.numericText())
                                .animation(.snappy(duration: 0.18, extraBounce: 0.0), value: desktopAlerts.soundVolumePercent)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .padding(.leading, 2)

                        Toggle(
                            L10n.tr("仅目标软件在后台时播放音效", "Only play when agent app is in background"),
                            isOn: $desktopAlerts.soundOnlyWhenBackground
                        )
                        .font(.caption)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .padding(.leading, 2)
                    }
                    .transition(IrisMotion.expandReveal)
                }
            }
        }
        .padding(12)
        .clipped()
        .liquidGlassCard(cornerRadius: 15)
    }

    private var unifiedStatesAndRulesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.tr("触发提醒的状态（手机 + 本机共用）", "Trigger States (Phone + Desktop)"))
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

            Divider().opacity(0.18)

            Toggle(L10n.tr("仅合盖或离开电脑时推送手机", "Push Phone Only When Away / Lid Closed"), isOn: $notifier.onlyWhenAway)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider().opacity(0.18)

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("手机推送宽限延迟", "Phone Grace Delay"))
                        .font(.callout)
                    Text(L10n.tr("期间若开盖处理则自动撤销推送", "Auto-cancels if you return in time"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.66))
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach(NativePhoneNotifier.graceOptions, id: \.self) { sec in
                        let selected = notifier.graceSeconds == sec
                        Button(action: {
                            withAnimation(IrisMotion.micro) {
                                notifier.graceSeconds = sec
                            }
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
                        .buttonStyle(TactileButtonStyle(pressScale: 0.94))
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

    private var quietHoursCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button(action: {
                    withAnimation(IrisMotion.disclosure) {
                        notifier.showQuietHoursSection.toggle()
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "moon.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(quiet.quietHoursEnabled ? .indigo : .secondary)
                        Text(L10n.tr("夜间勿扰时段", "Quiet Hours"))
                            .font(.callout.weight(.medium))
                        Text(quiet.scheduleLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.76))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.66))
                            .rotationEffect(.degrees(notifier.showQuietHoursSection ? 90 : 0))
                            .animation(IrisMotion.disclosure, value: notifier.showQuietHoursSection)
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
                VStack(alignment: .leading, spacing: 9) {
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
                .transition(IrisMotion.expandReveal)
            }

            Divider().opacity(0.18)

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("临时暂挂全部提醒", "Temporary Snooze"))
                        .font(.callout)
                    Text(quiet.isSnoozed
                        ? L10n.tr("剩余约 \(quiet.remainingSnoozeMinutes()) 分钟，仍保持合盖运行", "\(quiet.remainingSnoozeMinutes())m left — clamshell tasks keep running")
                        : L10n.tr("静默灯效、横幅、音效与手机推送", "Silences LED, banners, sounds & phone push"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.66))
                }
                Spacer()
                Button(action: {
                    withAnimation(IrisMotion.micro) {
                        if quiet.isSnoozed {
                            quiet.cancelSnooze()
                        } else {
                            quiet.snooze(minutes: 30)
                        }
                    }
                }) {
                    Text(quiet.isSnoozed ? L10n.tr("立即恢复", "Resume") : L10n.tr("暂挂 30m", "Snooze 30m"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                }
                .buttonStyle(TactileButtonStyle(pressScale: 0.95))
                .liquidGlassPill(tint: quiet.isSnoozed ? .indigo : nil)
            }
        }
        .padding(12)
        .clipped()
        .liquidGlassCard(cornerRadius: 15)
    }

    private func hourStepper(label: String, hour: Binding<Int>) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 11))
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
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.20, extraBounce: 0.0), value: hour.wrappedValue)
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
                    withAnimation(IrisMotion.disclosure) {
                        notifier.showWebhookSection.toggle()
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 11))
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
                            .foregroundStyle(Color.white.opacity(0.66))
                            .rotationEffect(.degrees(notifier.showWebhookSection ? 90 : 0))
                            .animation(IrisMotion.disclosure, value: notifier.showWebhookSection)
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
                VStack(alignment: .leading, spacing: 9) {
                    Divider().opacity(0.18)

                    Text(L10n.tr(
                        "粘贴 Bark / 飞书 / 企微 / 钉钉 / ntfy / Discord / Slack 或通用 Webhook 地址，自动识别协议：",
                        "Paste a Bark, Feishu, WeCom, DingTalk, ntfy, Discord, Slack, or JSON Webhook URL:"
                    ))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.76))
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
                        .buttonStyle(TactileButtonStyle(pressScale: 0.95))
                        .liquidGlassPill(tint: provider.isValid ? .teal : nil)
                        .disabled(!provider.isValid || notifier.isWebhookBusy)

                        if let status = notifier.lastWebhookStatus {
                            Text(status)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.76))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .transition(IrisMotion.expandReveal)
            }
        }
        .padding(12)
        .clipped()
        .liquidGlassCard(cornerRadius: 15)
    }

    private func stateChip(title: String, color: Color, isOn: Binding<Bool>) -> some View {
        let active = isOn.wrappedValue
        return Button(action: {
            withAnimation(IrisMotion.micro) {
                isOn.wrappedValue.toggle()
            }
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
        .buttonStyle(TactileButtonStyle(pressScale: 0.95))
    }

    private var footnoteBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.shield")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(L10n.tr(
                "手机端免装软件，通过你的 iCloud「AgentIris」提醒列表同步；开盖即自动清理。",
                "No extra phone app needed — syncs via your own iCloud Reminders and auto-cleans on lid open."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private var statusTint: Color {
        if !notifier.enabled { return .secondary }
        switch notifier.authState {
        case .authorized:
            return notifier.isICloudBacked ? Color(red: 0.16, green: 0.89, blue: 0.36) : .orange
        case .notDetermined:
            return .accentColor
        case .denied:
            return .orange
        }
    }

    private var statusSubtitleColor: Color {
        if notifier.authState == .denied || (notifier.authState == .authorized && !notifier.isICloudBacked) {
            return .orange
        }
        return .secondary
    }

    private var syncSubtitle: String {
        switch notifier.authState {
        case .authorized:
            if notifier.isICloudBacked {
                return notifier.enabled
                    ? L10n.tr("已接入 \(notifier.syncSourceName) · 零第三方软件推送 iPhone / Watch", "Connected via \(notifier.syncSourceName) · Push to iPhone & Watch")
                    : L10n.tr("已授权（\(notifier.syncSourceName)），开启右侧开关生效", "Authorized (\(notifier.syncSourceName)) — toggle on to enable")
            } else {
                return L10n.tr("当前为本机提醒列表，未检测到 iCloud 同步", "Local Reminders only — iCloud not detected")
            }
        case .notDetermined:
            return L10n.tr("首次开启需授权「提醒事项」，仅写入专用 AgentIris 列表", "Grants Reminders access to manage a dedicated AgentIris list")
        case .denied:
            return L10n.tr("提醒事项权限未开启，点击下方前往系统设置", "Reminders permission denied — open System Settings")
        }
    }
}
