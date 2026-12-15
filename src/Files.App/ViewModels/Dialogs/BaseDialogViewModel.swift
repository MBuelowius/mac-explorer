// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

// macOS: ObservableObject property change notifications -> one subject the dialog listens to.
@MainActor
class BaseDialogViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()

    var title: String?
    var primaryButtonEnabled = false { didSet { propertyChanged.send("primaryButtonEnabled") } }
    var primaryButtonText: String?
    var secondaryButtonText: String?
    var closeButtonText: String?

    var primaryButtonClickCommand: (@MainActor () -> Void)?
    var secondaryButtonClickCommand: (@MainActor () -> Void)?
}
