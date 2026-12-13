// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

import AppKit

// macOS: WinUI GridView reflow on size changes -> AppKit flow layout invalidation on a width change.
public final class AdaptiveGridView: NSCollectionViewFlowLayout {
    public override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        guard let collectionView else { return true }
        return collectionView.bounds.width != newBounds.width || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }

    // macOS: ItemsWrapGrid packs each row from the left with fixed spacing; the flow layout spreads the leftover width
    // between the items instead. Whole rows are repacked and then clipped to the rect, since the spread frames that
    // the flow layout matches against differ from the packed ones.
    public override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        var x = sectionInset.left
        var rowY = -CGFloat.greatestFiniteMagnitude
        let rows = NSRect(x: 0, y: rect.minY, width: collectionViewContentSize.width, height: rect.height)
        return super.layoutAttributesForElements(in: rows).map { original in
            guard original.representedElementCategory == .item,
                  let attributes = original.copy() as? NSCollectionViewLayoutAttributes else { return original }
            if attributes.frame.minY != rowY {
                rowY = attributes.frame.minY
                x = sectionInset.left
            }
            attributes.frame.origin.x = x
            x += attributes.frame.width + minimumInteritemSpacing
            return attributes
        }.filter { $0.frame.intersects(rect) }
    }

    public override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let attributes = super.layoutAttributesForItem(at: indexPath) else { return nil }
        let row = NSRect(x: 0, y: attributes.frame.minY, width: collectionViewContentSize.width, height: attributes.frame.height)
        return layoutAttributesForElements(in: row).first { $0.indexPath == indexPath } ?? attributes
    }
}
