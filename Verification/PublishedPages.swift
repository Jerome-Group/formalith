import AppKit
import WebKit

/// Loads the same static pages GitHub Pages serves, with no server or network dependency.
@main @MainActor
struct PublishedPages {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for width in [320, 390, 740, 1024, 1440] {
            for name in ["index", "guide", "usage"] {
                try await check(folder, name: name, width: width)
            }
            print("WebKit passed at \(width) px")
        }
    }

    static func check(_ folder: URL, name: String, width: Int) async throws {
        let frame = CGRect(x: 0, y: 0, width: width, height: 850)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let web = WKWebView(frame: frame)
        web.appearance = NSAppearance(named: [390, 1024].contains(width) ? .darkAqua : .aqua)
        window.contentView = web
        defer { window.contentView = nil }
        web.loadFileURL(folder.appendingPathComponent(name + ".html"), allowingReadAccessTo: folder)
        for _ in 0..<200 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        let result = try await web.evaluateJavaScript("""
        (() => {
          const errors = [];
          const expect = (ok, what) => { if (!ok) errors.push(what); };
          const byId = id => document.getElementById(id);
          const fits = () => document.documentElement.scrollWidth <= innerWidth;
          expect(document.readyState === 'complete' && byId('main'), 'document');
          expect(fits(), 'horizontal overflow');
          if ('\(name)' === 'index') {
            const question = document.querySelector('#study details');
            expect(question && !question.open, 'lesson needs a closed answer');
            question?.querySelector('summary')?.click();
            expect(question?.open && question.querySelector('p')?.innerText.includes('Normality') && fits(),
                   'lesson answer did not open');
            expect(document.querySelector('.calculation a')?.getAttribute('href') ===
                   document.querySelector('.calculation img')?.getAttribute('src') &&
                   document.querySelectorAll('.device-shots a img').length === 2, 'missing product examples');
            const controls = document.querySelectorAll('[data-view]');
            expect(controls.length > 0, 'missing tour');
            for (const button of controls) {
              button.click();
              expect(button.getAttribute('aria-pressed') === 'true' &&
                     byId('screen').src.endsWith(button.dataset.view + '.webp') && fits(), button.dataset.view);
            }
          }
          if ('\(name)' === 'guide') {
            const items = [...document.querySelectorAll('.chapter')];
            expect(items.length > 0 && items.every(item => document.querySelector('#topics a[href="#'+item.id+'"]')), 'guide index');
            const key = (target, value) => target.dispatchEvent(new KeyboardEvent('keydown', {key:value,bubbles:true}));
            if (innerWidth <= 900) {
              byId('chapters').click();
              expect(!byId('topics').hidden && fits(), 'contents did not open');
              key(document.body, 'Escape');
              expect(byId('topics').hidden, 'contents did not close');
            }
            key(document.body, '/');
            const input = byId('query');
            expect(byId('lookup').open && document.activeElement === input, 'search focus');
            for (const [term, id] of [['pencil','input'],['paired Mac','pair'],['LaTeX','latex']]) {
              input.value = term;
              input.dispatchEvent(new Event('input'));
              expect(byId('hits').querySelector('a')?.hash === '#' + id && fits(), term);
            }
            key(input, 'Enter');
            expect(!byId('lookup').open && location.hash === '#latex', 'open result');
          }
          return errors.join(', ');
        })()
        """)
        let errors = result as? String ?? "No response from WebKit"
        if !errors.isEmpty {
            throw NSError(domain: "PublishedPages", code: width,
                          userInfo: [NSLocalizedDescriptionKey: "\(name) at \(width) px · \(errors)"])
        }
    }
}
