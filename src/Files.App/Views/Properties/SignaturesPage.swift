// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension Properties {
    @MainActor
    final class SignaturesPage: BasePropertiesPage {
        private var signaturesViewModel: SignaturesViewModel?

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            guard let item = parameter.parameter as? ListedItem else { return }
            let vm = SignaturesViewModel(item)
            signaturesViewModel = vm

            let noSignatureFound = PropertiesStyles.propertyValue("NoSignatureFound".getLocalizedResource())
            let list = NSStackView()
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 16
            list.setAccessibilityLabel("SignatureList".getLocalizedResource())
            fill(with: PropertiesStyles.tab([noSignatureFound, list]))

            PropertiesStyles.observe(self) { [weak self] in
                noSignatureFound.isHidden = !vm.noSignatureFound
                list.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for (index, signature) in vm.signatures.enumerated() {
                    guard let self else { return }
                    let view = self.signatureView(signature, index)
                    list.addArrangedSubview(view)
                    view.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                }
            }
        }

        private func signatureView(_ signature: SignatureInfoItem, _ index: Int) -> NSView {
            let glyph = NSImageView(image: NSImage(systemSymbolName: signature.glyph, accessibilityDescription: nil)!)
            glyph.contentTintColor = signature.verified ? .systemGreen : .systemRed
            let issuedTo = PropertiesStyles.sectionHeader(signature.issuedTo)
            let verified = NSTextField(labelWithString: signature.verifiedTimestamp)
            verified.textColor = .secondaryLabelColor
            let details = NSButton(title: "Details".getLocalizedResource(), target: self, action: #selector(openDetails))
            details.tag = index
            let header = NSStackView(views: [glyph, issuedTo, verified, NSView(), details])
            let grid = PropertiesStyles.grid([
                [PropertiesStyles.propertyName("SettingsAboutVersionTitle"), PropertiesStyles.propertyValue(signature.version)],
                [PropertiesStyles.propertyName("IssuedBy"), PropertiesStyles.propertyValue(signature.issuedBy)],
                [PropertiesStyles.propertyName("IssuedTo"), PropertiesStyles.propertyValue(signature.issuedTo)],
                [PropertiesStyles.propertyName("ValidFrom"), PropertiesStyles.propertyValue(signature.validFromTimestamp)],
                [PropertiesStyles.propertyName("ValidTo"), PropertiesStyles.propertyValue(signature.validToTimestamp)]
            ])
            let stack = NSStackView(views: [header, grid])
            stack.orientation = .vertical
            stack.alignment = .leading
            header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return stack
        }

        @objc private func openDetails(_ sender: NSButton) {
            guard let window, let signature = signaturesViewModel?.signatures[sender.tag] else { return }
            signature.openDetails(window)
        }

        override func dispose() {
            super.dispose()
            signaturesViewModel?.dispose()
        }
    }
}
