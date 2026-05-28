//
//  Item.swift
//  GuardMode
//
//  Created by Navjot Singh on 2026-05-27.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
