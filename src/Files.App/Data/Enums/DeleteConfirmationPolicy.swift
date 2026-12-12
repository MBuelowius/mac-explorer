// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum DeleteConfirmationPolicies: Int, Codable {
    case always
    case permanentOnly
    case never
}
