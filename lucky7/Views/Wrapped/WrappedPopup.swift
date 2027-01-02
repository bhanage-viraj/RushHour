// Views/Wrapped/WrappedPopup.swift
// Shown once, the first time the app opens with a Wrapped waiting.

import SwiftUI

struct WrappedPopup: View {
    static let shownKey = "wrapped2026PopupShown"

    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }

                Image(.wrappedLogo)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 230)
                    .accessibilityHidden(true)

                Text("Your \(String(YearWrapped.year)) Wrapped is ready")
                    .font(.system(size: 20, weight: .bold))
                    .padding(.top, 18)

                Text("See how far you've come this year")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 6)

                Button(action: onOpen) {
                    Text("TAKE THE RIDE")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Take the ride")
                .padding(.top, 24)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 10)
            .background(.black, in: RoundedRectangle(cornerRadius: 28))
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(WrappedBanner.border, lineWidth: 2)
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 28)
            .accessibilityAddTraits(.isModal)
        }
    }
}
