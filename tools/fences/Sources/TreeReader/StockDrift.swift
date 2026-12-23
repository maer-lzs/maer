// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

/// The one check of a fence's stock: what the tree holds against what the
/// stock allows, in both directions. A count above its entry is growth; a
/// count below it is padding, a free place a new site would take unseen; an
/// entry at zero names nothing. A stock is written to the count in the
/// commit that changes the count. A fixed cap that is a rule is no stock.
public enum StockDrift {
    /// Every finding of a stock kept per name. Names the scan found nothing
    /// in may be left out of `counts`.
    public static func findings(counts: [String: Int], stock: [String: Int]) -> [String] {
        var out: [String] = []
        for (name, count) in counts.sorted(by: { $0.key < $1.key }) where count > (stock[name] ?? 0) {
            out.append("\(name): \(count) > \(stock[name] ?? 0), grown")
        }
        for (name, allowed) in stock.sorted(by: { $0.key < $1.key }) {
            let count = counts[name] ?? 0
            if allowed <= 0 {
                out.append("\(name): an entry at \(allowed)")
            } else if count < allowed {
                out.append("\(name): \(count) < \(allowed), padding")
            }
        }
        return out
    }

    /// The finding of a stock kept as one total, nil when the count is the stock.
    public static func total(_ found: Int, stock: Int) -> String? {
        if found > stock { return "\(found) > \(stock), grown" }
        if found < stock { return "\(found) < \(stock), padding" }
        return nil
    }
}
