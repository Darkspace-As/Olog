import SwiftUI
import WebKit

/// Isolated from the PlayLog archive and the system browser's cookie jar.
@MainActor private final class DetailWebSession:NSObject,ObservableObject,WKNavigationDelegate {
    let view:WKWebView
    @Published var current:URL?
    @Published var loading=true
    @Published var failed=false
    @Published var canGoBack=false

    override init() {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback=true
        view=WKWebView(frame:.zero,configuration:config)
        super.init()
        view.navigationDelegate=self
        view.allowsBackForwardNavigationGestures=true
    }

    func open(_ url:URL) {
        guard Self.allowed(url) else {failed=true;loading=false;return}
        failed=false;loading=true;current=url
        view.load(URLRequest(url:url))
    }
    static func allowed(_ url:URL) -> Bool {
        url.scheme=="https" && url.host != nil && url.user==nil && url.password==nil && url.port==nil
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard let url=action.request.url,Self.allowed(url) else {decisionHandler(.cancel);return}
        if action.targetFrame==nil {
            decisionHandler(.cancel)
            open(url)
        } else {decisionHandler(.allow)}
    }
    func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!) {
        loading=true;failed=false
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        if let url=webView.url,Self.allowed(url) {current=url}
        loading=false;canGoBack=webView.canGoBack
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        if (error as NSError).code != NSURLErrorCancelled {loading=false;failed=true}
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        self.webView(webView,didFail:navigation,withError:error)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {failed=true;loading=false}
}

private struct DetailWebContent:UIViewRepresentable {
    let session:DetailWebSession
    func makeUIView(context:Context)->WKWebView {session.view}
    func updateUIView(_ uiView:WKWebView,context:Context) {}
    static func dismantleUIView(_ uiView:WKWebView,coordinator:()) {uiView.stopLoading()}
}

struct DetailBrowser:View {
    let title:String
    let url:URL
    var score:Int?=nil
    @Environment(\.openURL) private var openURL
    @StateObject private var session=DetailWebSession()

    var body:some View {
        let address=session.current ?? url
        VStack(spacing:0) {
            if let score {
                HStack {
                    Text(String(score)).font(.title.bold().monospacedDigit()).padding(9)
                        .background(Color.teal.opacity(0.15),in:.rect(cornerRadius:12))
                    VStack(alignment:.leading) {
                        Text("Metacritic").font(.headline)
                        Text("Steam 收录 · 媒体综合评分 / 100").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(.horizontal).padding(.vertical,8)
            }
            HStack {
                if session.canGoBack {
                    Button {session.view.goBack()} label:{Image(systemName:"chevron.left")}.accessibilityLabel("上一网页")
                }
                Label(address.host ?? title,systemImage:"lock").lineLimit(1)
                Spacer()
                if session.loading {ProgressView().controlSize(.mini)}
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal).frame(height:32)
            Divider()
            DetailWebContent(session:session).overlay {
                if session.failed {
                    ContentUnavailableView {
                        Label("网页暂时无法载入",systemImage:"network.slash")
                    } description: {Text(address.host ?? title)} actions:{Button("重新载入"){session.open(address)}}
                    .background(.background)
                }
            }
        }.modifier(PlayLogPageChrome(title:title))
            .task(id:url){session.open(url)}
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Menu {
                        Button {UIPasteboard.general.url=address} label:{Label("复制链接",systemImage:"doc.on.doc")}
                        Button {session.open(address)} label:{Label("刷新",systemImage:"arrow.clockwise")}
                        ShareLink(item:address){Label("分享",systemImage:"square.and.arrow.up")}
                        Button {openURL(address)} label:{Label("在浏览器打开",systemImage:"safari")}
                    } label:{Image(systemName:"safari")}.accessibilityLabel("网页操作")
                }
            }
    }
}
