import Foundation

/// Open-source notices shown in both apps (Mac menu bar app and iPhone companion).
/// Roomies is built on LimitBar by dancik, under the MIT License; the license requires this notice to ship
/// with every copy, including paid ones. Keep the text identical to the repository's LICENSE file.
public enum Acknowledgements {
    public struct Notice: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let url: URL?
        public let license: String
    }

    public static let notices: [Notice] = [
        Notice(name: "LimitBar", url: URL(string: "https://github.com/dancik/limitbar"), license: limitBarMIT),
    ]

    public static let limitBarMIT = """
    MIT License

    Copyright (c) 2026 dancik

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
    """
}
