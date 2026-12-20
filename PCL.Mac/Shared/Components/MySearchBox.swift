//
//  MySearchBox.swift
//  PCL.Mac
//
//  Created by YiZhiMCQiu on 2025/7/29.
//

import SwiftUI

struct MySearchBox: View {
    @Binding private var query: String
    @FocusState private var isFocused: Bool
    @State private var hitTestExclusions: [CGRect] = []
    private let placeholder: String
    private let onSubmit: (String) -> Void
    
    init(query: Binding<String>, placeholder: String, onSubmit: @escaping (String) -> Void) {
        self._query = query
        self.placeholder = placeholder
        self.onSubmit = onSubmit
    }
    
    var body: some View {
        TitlelessMyCard {
            HStack {
                Image("SearchIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16)
                TextField(text: $query) {
                    Text(placeholder)
                        .foregroundStyle(Color(hex: 0x8C8C8C))
                }
                .focused($isFocused)
                .font(.custom("PCL English", size: 16))
                .textFieldStyle(.plain)
                .background(GeometryReader { proxy in
                    Color.clear.preference(
                        key: SearchBoxHitTestExclusionKey.self,
                        value: [proxy.frame(in: .named("searchBox"))]
                    )
                })
                .onChange(of: query) {
                    if query.count > 50 {
                        query = String(query.prefix(50))
                    }
                }
                .onSubmit {
                    isFocused = false
                    onSubmit(query)
                }
                Spacer()
                if !query.isEmpty {
                    Image(systemName: "xmark")
                        .bold()
                        .background(GeometryReader { proxy in
                            Color.clear.preference(
                                key: SearchBoxHitTestExclusionKey.self,
                                value: [proxy.frame(in: .named("searchBox"))]
                            )
                        })
                        .onTapGesture {
                            query.removeAll()
                            onSubmit(query)
                        }
                }
            }
        }
        .coordinateSpace(name: "searchBox")
        // 卡片背景的实际高度大于布局高度，扩大的点击层要覆盖完整背景，同时让输入框和清除按钮接收点击。
        .overlay(alignment: .top) {
            GeometryReader { _ in
                Color.clear
                    .contentShape(SearchBoxHitTestShape(excluded: hitTestExclusions), eoFill: true)
                    .onTapGesture {
                        isFocused = true
                    }
            }
            .frame(height: 54)
        }
        .onPreferenceChange(SearchBoxHitTestExclusionKey.self) {
            hitTestExclusions = $0
        }
        .frame(height: 40)
        .padding(.bottom, -7)
    }
}

private struct SearchBoxHitTestExclusionKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

private struct SearchBoxHitTestShape: Shape {
    let excluded: [CGRect]
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        for excludedRect in excluded {
            path.addRect(excludedRect.intersection(rect))
        }
        return path
    }
}

#Preview {
    MySearchBox(query: .constant("a"), placeholder: "搜索 Mod 在输入框中按下 Enter 以进行搜索") { query in
        print(query)
    }
    .padding()
}
