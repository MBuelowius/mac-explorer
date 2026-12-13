// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

import AppKit

// macOS: WinUI GridView reflow on size changes -> AppKit flow layout invalidation on a width change.
public final class AdaptiveGridView: NSCollectionViewFlowLayout {
    public override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        guard let collectionView else { return true }
        return collectionView.bounds.width != newBounds.width || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}
