import SwiftUI

/// 디스크에 보관한 AI의 작업 기록.
struct ActivityHistoryView: View {
    let log: ActivityLog
    let close: () -> Void
    @State private var records: [ActivityRecord]?
    @State private var query = ""
    @State private var asksToClear = false

    /// 번호는 목록 전체에서 겹치지 않아야 한다. 날짜마다 새로 매기면 다른 날의 줄이 잘못 그려진다.
    private struct Row: Identifiable {
        let id: Int
        let record: ActivityRecord
    }

    private var days: [(day: Date, rows: [Row])] {
        let found = (records ?? []).enumerated().filter { $0.element.matches(query) }.map { Row(id: $0.offset, record: $0.element) }
        return Dictionary(grouping: found) { Calendar.current.startOfDay(for: $0.record.time) }
            .sorted { $0.key > $1.key }.map { (day: $0.key, rows: $0.value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("AI 작업 기록").font(.title2.bold())
                Spacer()
                TextField("AI, 도구, 내용, 도메인 검색", text: $query).textFieldStyle(.roundedBorder).frame(width: 240)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button("모두 지우기…", role: .destructive) { asksToClear = true }.disabled(records?.isEmpty != false)
                Text("\(ActivityLog.daysKept)일 동안 이 맥에만 보관합니다.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("닫기", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 640, height: 520)
        .task { records = await log.records() }
        .confirmationDialog("작업 기록을 모두 지울까요?", isPresented: $asksToClear) {
            Button("모두 지우기", role: .destructive) {
                Task {
                    await log.clear()
                    records = await log.records()
                }
            }
        } message: {
            Text("되돌릴 수 없습니다. 활동 패널에 보이는 목록은 앱을 끌 때까지 남습니다.")
        }
    }

    @ViewBuilder private var content: some View {
        if records == nil {
            ProgressView()
        } else if days.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "아직 기록이 없습니다" : "맞는 기록이 없습니다", systemImage: "clock.arrow.circlepath")
        } else {
            List {
                ForEach(days, id: \.day) { group in
                    Section(group.day.formatted(date: .complete, time: .omitted)) {
                        ForEach(group.rows) { RecordRow(record: $0.record) }
                    }
                }
            }.clipShape(.rect(cornerRadius: 8))
        }
    }
}

private struct RecordRow: View {
    let record: ActivityRecord

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: record.error == nil ? "checkmark" : "exclamationmark.triangle")
                .foregroundStyle(record.error == nil ? Color.secondary : .orange).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.tool).bold()
                    Text(record.detail).lineLimit(1).truncationMode(.middle).help(record.detail)
                }
                Text([record.ai, record.host, record.error ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(record.time, format: .dateTime.hour().minute().second()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
