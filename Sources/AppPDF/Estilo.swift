import AppKit
import SwiftUI

/// Los colores y la letra de la app, tomados del planeador: petróleo sobre gris neutro, y Fira Sans.
enum Estilo {
    private static func color(_ claro: UInt32, _ oscuro: UInt32) -> Color {
        func c(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(oscuro) : c(claro) })
    }

    static let fondo = color(0xF2F3F4, 0x121416)
    static let superficie = color(0xFFFFFF, 0x1A1D20)
    static let hundido = color(0xF7F8F8, 0x151719)
    static let tinta = color(0x16191C, 0xE6E8EA)
    static let suave = color(0x5D636B, 0x9AA0A8)
    static let linea = color(0xDADDE1, 0x2D3135)
    static let acento = color(0x1F5F7A, 0x7CB8D1)
    static let sobreAcento = color(0xFFFFFF, 0x121416)
    static let acentoSuave = color(0xE1EDF2, 0x1C2C34)
    static let error = color(0xB03426, 0xF06E5C)
    static let radio = 6.0
}

extension Font {
    static func fira(_ tamano: Double, _ peso: Font.Weight = .regular) -> Font {
        .custom(peso == .semibold ? "FiraSans-SemiBold" : peso == .medium ? "FiraSans-Medium" : "FiraSans-Regular", size: tamano)
    }
}

/// El botón de la acción principal de cada pantalla. Solo hay uno a la vez.
struct BotonPrincipal: ButtonStyle {
    @Environment(\.isEnabled) private var activo
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fira(13, .medium))
            .foregroundStyle(activo ? Estilo.sobreAcento : Estilo.suave)
            .padding(.horizontal, 16)
            .frame(minHeight: 30)
            .background(activo ? Estilo.acento.opacity(configuration.isPressed ? 0.8 : 1) : Estilo.linea, in: RoundedRectangle(cornerRadius: Estilo.radio))
    }
}

struct BotonSimple: ButtonStyle {
    @Environment(\.isEnabled) private var activo
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fira(12.5))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(activo ? Estilo.tinta : Estilo.suave.opacity(0.6))
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(configuration.isPressed ? Estilo.acentoSuave : Estilo.superficie, in: RoundedRectangle(cornerRadius: Estilo.radio))
            .overlay(RoundedRectangle(cornerRadius: Estilo.radio).stroke(Estilo.linea))
    }
}

/// Una opción con su nombre encima.
struct Campo<Contenido: View>: View {
    let nombre: String
    var ayuda: String?
    @ViewBuilder let contenido: Contenido

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(nombre).font(.fira(12, .medium)).foregroundStyle(Estilo.tinta)
            contenido
            if let ayuda { Text(ayuda).font(.fira(11.5)).foregroundStyle(Estilo.suave).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
