import SwiftUI

/// Shows an optional source beside the tool name, wrapping at larger text sizes.
struct HostServiceTitle: View {
    let serviceName: String
    var sourceName: String?

    var body: some View {
        if let sourceName {
            Text("\(Text(serviceName)) \(Text(sourceName).font(.subheadline).fontWeight(.regular).foregroundStyle(Color.secondary))")
                .multilineTextAlignment(.leading)
        } else {
            Text(serviceName)
        }
    }
}
