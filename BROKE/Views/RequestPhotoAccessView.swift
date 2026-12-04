//
//  RequestPhotoAccessView.swift
//  BROKE
//
//  Created by Punyaphat Surakiatkamjorn on 20/4/2568 BE.
//

import SwiftUI
import PhotosUI

struct RequestPhotoAccessView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeManager
    @State private var accessStatus: PHAuthorizationStatus = .notDetermined

    private var granted: Bool { accessStatus == .authorized || accessStatus == .limited }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Circle().fill(theme.core)
                    if theme.hasMascot {
                        MascotView(size: 58, mood: granted ? .celebrate : .alert)
                    } else {
                        Image(systemName: granted ? "checkmark" : "photo.on.rectangle")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(granted ? theme.okFg : theme.accentText)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 72, height: 72)
                .padding(5)
                .background(Circle().fill(theme.shell))
                .overlay(Circle().strokeBorder(theme.ring, lineWidth: 1))
                .padding(.top, 24)

                Text("Let BROKE read your slips")
                    .font(.jakarta(30, .heavy))
                    .tracking(-1.2)
                    .foregroundStyle(theme.ink)
                    .padding(.top, 22)
                Text("We look for bank slips in your photo library and fill in the amount, date, bank and reference for you. Only slips saved after your scan start date are read.")
                    .font(.jakarta(15))
                    .lineSpacing(4)
                    .foregroundStyle(theme.muted)
                    .padding(.top, 10)

                BezelShell(title: "Albums we watch") {
                    VStack(spacing: 0) {
                        ForEach(PhotoService.albumNames, id: \.self) { name in
                            HStack(spacing: 12) {
                                Image(systemName: "photo.stack")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(theme.accentText)
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(theme.pillBg))
                                Text(name).font(.jakarta(14, .medium)).foregroundStyle(theme.ink)
                                Spacer()
                            }
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if name != PhotoService.albumNames.last { Rectangle().fill(theme.line).frame(height: 1) }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .bezelCore()
                }
                .padding(.top, 22)

                VStack(spacing: 6) {
                    IslandButton(granted ? "Access granted" : "Allow photo access", systemImage: granted ? "checkmark" : "arrow.up.right") {
                        requestPhotoLibraryAccess()
                    }
                    .disabled(granted)
                    Button { dismiss() } label: {
                        Text(granted ? "Close" : "Not now")
                            .font(.jakarta(15, .semibold))
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(PressableStyle())
                }
                .padding(.top, 24)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(theme.bg.ignoresSafeArea())
        .motion(Motion.spring, value: granted)
        .onAppear {
            checkPhotoLibraryAccess()
        }
    }

    private func checkPhotoLibraryAccess() {
        accessStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    private func requestPhotoLibraryAccess() {
        if granted { return }

        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            DispatchQueue.main.async {
                self.accessStatus = status
            }
        }
    }
}
