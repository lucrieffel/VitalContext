//
//  VitalContextApp.swift
//  VitalContext
//
//  Created by Luc Rieffel on 9/8/26.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@main
struct VitalContextApp: App {
    init() {
        Self.configureBarAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.light)
                .tint(Theme.Palette.accent)
        }
    }

    // Give the native tab bar and nav bar the warm cream backdrop and green selection tint once
    // at launch, so every NavigationStack / TabView inherits the look without per-view tweaks.
    // UIKit appearance proxies only; the Mac build keeps the system bars.
    private static func configureBarAppearance() {
        #if canImport(UIKit)
        let accent = UIColor(Theme.Palette.accent)
        let secondary = UIColor(Theme.Palette.secondaryText)
        let canvas = UIColor(Theme.Palette.background)
        let primary = UIColor(Theme.Palette.primaryText)

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = canvas
        tab.shadowColor = UIColor(Theme.Palette.divider)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.selected.iconColor = accent
            item.selected.titleTextAttributes = [.foregroundColor: accent]
            item.normal.iconColor = secondary
            item.normal.titleTextAttributes = [.foregroundColor: secondary]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = canvas
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: primary]
        nav.largeTitleTextAttributes = [.foregroundColor: primary]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = accent
        #endif
    }
}
