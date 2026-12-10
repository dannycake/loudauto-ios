// Where the sound goes (the phone, AirPlay, Bluetooth): the system's route picker.
import AVKit
import SwiftUI

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .secondaryLabel
        picker.activeTintColor = UIColor(Theme.green)
        picker.prioritizesVideoDevices = false
        picker.accessibilityLabel = "Output"
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}
