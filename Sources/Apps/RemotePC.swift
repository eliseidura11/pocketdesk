import SwiftUI

/// Programele de Windows (Premiere Pro, jocuri) nu pot rula pe iPhone, dar pot fi
/// transmise de pe PC prin Moonlight. Un click în fereastră deschide pagina Moonlight.
struct RemotePCContent: View {
    static let moonlight = URL(string: "https://apps.apple.com/app/id1000551566")!

    private let steps = [
        "Pe PC: instalează Sunshine (gratuit, github.com/LizardByte/Sunshine).",
        "Pe iPhone: instalează Moonlight din App Store.",
        "În Moonlight alege PC-ul, apoi scrie codul PIN în pagina Sunshine de pe PC.",
        "Alege „Desktop” și pornește Premiere Pro sau jocul ca de obicei.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("PC-ul tău, pe monitorul acesta", systemImage: "desktopcomputer")
                .font(.system(size: 21, weight: .bold))
            Text("Premiere Pro și jocurile de PC rulează pe calculator, iar imaginea ajunge aici.")
                .foregroundStyle(.white.opacity(0.7))
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1).").fontWeight(.bold).foregroundStyle(.white.opacity(0.6))
                    Text(step)
                }
            }
            Text("Deschide Moonlight")
                .fontWeight(.semibold)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Color(red: 0.29, green: 0.42, blue: 0.97), in: Capsule())
            Text("Cât timp folosești Moonlight, el preia monitorul în locul PocketDesk.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.6))
            Spacer(minLength: 0)
        }
        .font(.system(size: 15))
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.11))
    }
}
