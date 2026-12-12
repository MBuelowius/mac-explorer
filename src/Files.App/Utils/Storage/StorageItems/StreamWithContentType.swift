// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: WinRT IRandomAccessStreamWithContentType -> a Foundation InputStream and MIME type.
struct StreamWithContentType {
    let stream: InputStream
    let contentType: String
}
