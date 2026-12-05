import SwiftUI
import WebKit

enum WebLoginStage: Equatable {
    case idle
    case loading
    case filling
    case waitingForVerification
    case openingMyCoach
    case capturingToken
    case success
    case failed(String)
}

struct WebLoginView: NSViewRepresentable {
    let url: URL
    @Binding var token: String
    @Binding var isLoggedIn: Bool
    let username: String
    let password: String
    let automaticallySubmit: Bool
    @Binding var stage: WebLoginStage

    private let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5.2 Safari/605.1.15"

    init(
        url: URL,
        token: Binding<String>,
        isLoggedIn: Binding<Bool>,
        username: String = "",
        password: String = "",
        automaticallySubmit: Bool = false,
        stage: Binding<WebLoginStage> = .constant(.idle)
    ) {
        self.url = url
        self._token = token
        self._isLoggedIn = isLoggedIn
        self.username = username
        self.password = password
        self.automaticallySubmit = automaticallySubmit
        self._stage = stage
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = safariUserAgent
        webView.allowsBackForwardNavigationGestures = true

        // JS注入：拦截fetch/XHR，只捕获 ondemand.china-dt.com 域的 Bearer token
        let interceptScript = """
        (function() {
            var redirected = false;
            var _tokenCaptured = false;

            function isOnDemandDomain() {
                return window.location.hostname.indexOf('ondemand.china-dt.com') !== -1;
            }

            function getURL(input) {
                if (typeof input === 'string') return input;
                if (input && input.url) return input.url;
                return '';
            }

            function extractAuthFromHeaders(headersObj) {
                if (!headersObj) return null;
                try {
                    if (headersObj.Authorization) return headersObj.Authorization;
                    if (headersObj.get) {
                        try { return headersObj.get('Authorization'); } catch(e) {}
                    }
                    if (typeof headersObj.forEach === 'function') {
                        var found = null;
                        headersObj.forEach(function(v, k) {
                            if (k.toLowerCase() === 'authorization') found = v;
                        });
                        return found;
                    }
                } catch(e) {}
                return null;
            }

            function captureToken(authValue) {
                if (_tokenCaptured) return;
                if (!isOnDemandDomain()) return;
                if (authValue && authValue.startsWith('Bearer ')) {
                    _tokenCaptured = true;
                    window.webkit.messageHandlers.tokenHandler.postMessage({
                        type: 'token',
                        value: authValue.substring(7)
                    });
                }
            }

            function tryExtractMyCoach(data) {
                if (redirected || !data) return false;
                try {
                    var obj = typeof data === 'string' ? JSON.parse(data) : data;
                    var apps = null;
                    // 新结构：queryUndeletedAppList 返回 data 为应用数组
                    if (obj && obj.data && typeof obj.data.length === 'number') {
                        apps = obj.data;
                    } else if (obj && obj.data && obj.data.userInfoVo && obj.data.userInfoVo.appList) {
                        apps = obj.data.userInfoVo.appList;
                    }
                    if (apps) {
                        for (var i = 0; i < apps.length; i++) {
                            if (apps[i].appCode === 'MyCoach' && apps[i].appUrl) {
                                redirected = true;
                                window.webkit.messageHandlers.tokenHandler.postMessage({
                                    type: 'mycoach_redirect',
                                    value: apps[i].appUrl
                                });
                                return true;
                            }
                        }
                    }
                } catch(e) {}
                return false;
            }

            // === Fetch 拦截 ===
            var origFetch = window.fetch;
            window.fetch = function() {
                var url = getURL(arguments[0]);
                var options = arguments[1] || {};

                if (isOnDemandDomain()) {
                    var auth = extractAuthFromHeaders(options.headers);
                    if (auth) captureToken(auth);
                    if (!auth && arguments[0] && arguments[0].headers) {
                        auth = extractAuthFromHeaders(arguments[0].headers);
                        if (auth) captureToken(auth);
                    }
                }

                var result = origFetch.apply(this, arguments);

                if (!redirected && (url.indexOf('/app/queryUndeletedAppList') !== -1 || url.indexOf('/oauth/userInfo') !== -1)) {
                    result.then(function(resp) {
                        var clone = resp.clone();
                        clone.text().then(function(text) {
                            tryExtractMyCoach(text);
                        }).catch(function() {});
                    }).catch(function() {});
                }

                return result;
            };

            // === XHR 拦截 ===
            var OrigXHR = window.XMLHttpRequest;
            window.XMLHttpRequest = function() {
                var xhr = new OrigXHR();
                var _url = '';
                var _method = '';

                xhr.open = function(method, url) {
                    _method = method;
                    _url = url;
                    return OrigXHR.prototype.open.apply(this, arguments);
                };

                xhr.setRequestHeader = function(header, value) {
                    if (isOnDemandDomain() && header.toLowerCase() === 'authorization' && !_tokenCaptured) {
                        captureToken(value);
                    }
                    return OrigXHR.prototype.setRequestHeader.apply(this, arguments);
                };

                xhr.addEventListener('load', function() {
                    if (!redirected && (_url.indexOf('/app/queryUndeletedAppList') !== -1 || _url.indexOf('/oauth/userInfo') !== -1)) {
                        tryExtractMyCoach(xhr.responseText);
                    }
                });

                return xhr;
            };
            window.XMLHttpRequest.prototype = OrigXHR.prototype;

            // 暴露方法供Swift调用：重置捕获状态
            window.__resetTokenCapture = function() {
                _tokenCaptured = false;
            };
        })();
        """

        let userScript = WKUserScript(
            source: interceptScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        configuration.userContentController.addUserScript(userScript)
        configuration.userContentController.add(context.coordinator, name: "tokenHandler")
        configuration.userContentController.add(context.coordinator, name: "loginAutomationHandler")

        context.coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: WebLoginView
        var tokenFound = false
        var redirectedToMyCoach = false
        var didStartDOMPolling = false
        var didAttemptCredentialMapping = false
        weak var webView: WKWebView?

        init(_ parent: WebLoginView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            updateStage(.loading)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            updateStage(.failed("页面加载失败：\(error.localizedDescription)"))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            updateStage(.failed("无法连接 MyWorkbench：\(error.localizedDescription)"))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let currentURL = webView.url?.absoluteString ?? "unknown"
            print("WebLoginView 页面加载完成: \(currentURL)")

            if !didAttemptCredentialMapping,
               parent.automaticallySubmit,
               !parent.username.isEmpty,
               !parent.password.isEmpty,
               currentURL.contains("login-keycloak.myworkbench.com") {
                didAttemptCredentialMapping = true
                injectCredentialMapping(into: webView)
            }

            if !redirectedToMyCoach,
               !currentURL.contains("login-keycloak.myworkbench.com"),
               (currentURL.contains("myworkbench.com") || currentURL.contains("login.myworkbench")) {
                if didAttemptCredentialMapping { updateStage(.waitingForVerification) }
                startDOMPolling()
            }

            // 进入 ondemand 域时，重置 token 捕获状态，准备捕获 MyCoach token
            if currentURL.contains("ondemand.china-dt.com") {
                updateStage(.capturingToken)
                tokenFound = false
                webView.evaluateJavaScript("if(window.__resetTokenCapture) window.__resetTokenCapture();", completionHandler: nil)
                print("进入 ondemand 域，已重置 token 捕获状态")
            }
        }

        /// 将原生输入映射到品牌方实际登录表单。凭证只存在于当前 WKWebView 内存，
        /// 不经本应用服务器，也不会打印或写入磁盘。保留真实浏览器链路以满足风控要求。
        private func injectCredentialMapping(into webView: WKWebView) {
            updateStage(.filling)
            let usernameLiteral = Self.javaScriptLiteral(parent.username)
            let passwordLiteral = Self.javaScriptLiteral(parent.password)
            let script = """
            (function() {
                var attempts = 0;
                function visible(el) {
                    if (!el || el.disabled) return false;
                    var rect = el.getBoundingClientRect();
                    var style = window.getComputedStyle(el);
                    return rect.width > 0 && rect.height > 0 && style.display !== 'none' && style.visibility !== 'hidden';
                }
                function setValue(el, value) {
                    var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
                    var setter = Object.getOwnPropertyDescriptor(proto, 'value');
                    if (setter && setter.set) setter.set.call(el, value); else el.value = value;
                    ['input', 'change', 'blur'].forEach(function(name) {
                        el.dispatchEvent(new Event(name, { bubbles: true }));
                    });
                }
                function report(type) {
                    try { window.webkit.messageHandlers.loginAutomationHandler.postMessage({ type: type }); } catch (_) {}
                }
                function findAndSubmit() {
                    attempts += 1;
                    var password = Array.from(document.querySelectorAll('input[type="password"]')).find(visible);
                    var users = document.querySelectorAll('input[type="email"], input[autocomplete="username"], input[name*="user" i], input[name*="email" i], input[id*="user" i], input[id*="email" i], input[type="text"]');
                    var username = Array.from(users).find(function(el) { return visible(el) && el !== password; });
                    if (!username || !password) {
                        if (attempts < 30) { setTimeout(findAndSubmit, 300); } else { report('not_found'); }
                        return;
                    }
                    setValue(username, __MYCOACH_USERNAME__);
                    setValue(password, __MYCOACH_PASSWORD__);
                    report('filled');
                    setTimeout(function() {
                        var form = password.form || username.form;
                        var submit = form && form.querySelector('button[type="submit"], input[type="submit"]');
                        if (!submit) submit = Array.from(document.querySelectorAll('button, input[type="submit"]')).find(function(el) {
                            var text = (el.innerText || el.value || '').trim().toLowerCase();
                            return visible(el) && (text.indexOf('登录') >= 0 || text.indexOf('sign in') >= 0 || text.indexOf('log in') >= 0);
                        });
                        if (submit && visible(submit)) {
                            report('submitted');
                            submit.click();
                        } else if (form) {
                            report('submitted');
                            if (form.requestSubmit) form.requestSubmit(); else form.submit();
                        } else {
                            report('filled_only');
                        }
                    }, 450);
                }
                findAndSubmit();
            })();
            """
            .replacingOccurrences(of: "__MYCOACH_USERNAME__", with: usernameLiteral)
            .replacingOccurrences(of: "__MYCOACH_PASSWORD__", with: passwordLiteral)
            webView.evaluateJavaScript(script) { [weak self] _, error in
                if let error {
                    self?.updateStage(.failed("无法自动填写，请在下方浏览器中继续：\(error.localizedDescription)"))
                }
            }
        }

        private static func javaScriptLiteral(_ value: String) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: [value]),
                  let array = String(data: data, encoding: .utf8) else { return "\"\"" }
            return String(array.dropFirst().dropLast())
        }

        private func updateStage(_ stage: WebLoginStage) {
            DispatchQueue.main.async { self.parent.stage = stage }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            print("WebLoginView 新窗口请求: \(navigationAction.request.url?.absoluteString ?? "unknown")")
            // 不再返回同一个 webView（macOS 26 中 SOAuthorizationCoordinator 会因此崩溃）
            // 改为在当前 webView 中加载请求，返回 nil 取消弹窗
            if let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        // === MyWorkbench DOM 轮询：查找并点击 MyCoach 卡片 ===
        private func startDOMPolling() {
            guard !didStartDOMPolling else { return }
            didStartDOMPolling = true
            updateStage(.openingMyCoach)

            let domScript = """
            (function() {
                var myCoachClicked = false;
                function findClickableAncestor(el) {
                    var cur = el;
                    for (var i = 0; i < 8 && cur; i++) {
                        var tag = (cur.tagName || '').toLowerCase();
                        if (tag === 'a' || tag === 'button' || cur.onclick || cur.getAttribute('role') === 'button' || (cur.style && cur.style.cursor === 'pointer')) return cur;
                        if (cur.__vue__ || cur._reactFiber$) return cur;
                        cur = cur.parentElement;
                    }
                    return el;
                }
                function triggerClick(el) {
                    if (myCoachClicked) return;
                    myCoachClicked = true;
                    ['mouseenter','mouseover','mousedown','mouseup','click'].forEach(function(t) {
                        el.dispatchEvent(new MouseEvent(t, {bubbles:true,cancelable:true,view:window,clientX:10,clientY:10}));
                    });
                }
                function findAndClick() {
                    if (myCoachClicked) return;
                    var candidates = document.querySelectorAll('a,button,[role="button"],[class*="card"],[class*="Card"],[class*="app"],[class*="App"],[class*="item"],[class*="Item"]');
                    for (var i = 0; i < candidates.length; i++) {
                        if ((candidates[i].textContent||'').indexOf('MyCoach') !== -1) { triggerClick(candidates[i]); return; }
                    }
                    var walker = document.createTreeWalker(document.body||document.documentElement, NodeFilter.SHOW_TEXT, null);
                    var node;
                    while ((node = walker.nextNode())) {
                        if (node.nodeValue && (node.nodeValue.trim()==='MyCoach'||node.nodeValue.trim()==='My Coach')) {
                            triggerClick(findClickableAncestor(node.parentElement)); return;
                        }
                    }
                }
                (function start() {
                    if (!document.body) { setTimeout(start, 100); return; }
                    new MutationObserver(function(muts) {
                        for (var i=0;i<muts.length;i++)
                            for (var j=0;j<muts[i].addedNodes.length;j++)
                                if (muts[i].addedNodes[j].nodeType===1 && (muts[i].addedNodes[j].textContent||'').indexOf('MyCoach')!==-1) { triggerClick(findClickableAncestor(muts[i].addedNodes[j])); return; }
                        findAndClick();
                    }).observe(document.body, {childList:true,subtree:true,characterData:true});
                    findAndClick();
                })();
                var a=0,t=setInterval(function(){a++;if(myCoachClicked||a>30){clearInterval(t);return;}findAndClick();},1000);
            })();
            """

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.webView?.evaluateJavaScript(domScript, completionHandler: nil)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "loginAutomationHandler",
               let body = message.body as? [String: String],
               let type = body["type"] {
                switch type {
                case "filled": updateStage(.filling)
                case "submitted", "filled_only": updateStage(.waitingForVerification)
                case "not_found": updateStage(.failed("未识别到登录表单，请在下方浏览器中手动登录"))
                default: break
                }
                return
            }

            guard let body = message.body as? [String: String], let type = body["type"], let value = body["value"] else { return }

            if type == "token" && !tokenFound {
                tokenFound = true
                print("捕获到 MyCoach token: \(value.prefix(30))...")
                DispatchQueue.main.async {
                    self.parent.token = value
                    self.parent.isLoggedIn = true
                    self.parent.stage = .success
                }
            } else if type == "mycoach_redirect" && !redirectedToMyCoach {
                redirectedToMyCoach = true
                updateStage(.openingMyCoach)
                print("检测到 MyWorkbench 登录成功，2.5秒后自动跳转到 MyCoach...")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    guard let self = self, let webView = self.webView else { return }
                    let escapedURL = value.replacingOccurrences(of: "'", with: "\\'")
                    webView.evaluateJavaScript("window.location.href = '\(escapedURL)';")
                    print("已自动跳转到 MyCoach")
                }
            }
        }
    }
}
