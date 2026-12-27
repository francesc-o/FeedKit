//
//  FeedParser.swift
//
//  Copyright (c) 2016 - 2018 Nuno Manuel Dias
//
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the "Software"), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in all
//  copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//  SOFTWARE.
//

import Foundation
import Dispatch
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// An RSS and Atom feed parser. `FeedParser` uses `Foundation`'s `XMLParser`.
public class FeedParser {
    
    private var data: Data?
    private var url: URL?
    private var xmlStream: InputStream?
    
    /// A FeedParser handler provider.
    var parser: FeedParserProtocol?
   
    /// Initializes the parser with the JSON or XML content referenced by the given URL.
    ///
    /// - Parameter URL: URL whose contents are read to produce the feed data
    public init(URL: URL) {
        self.url = URL
    }
    
    /// Initializes the parser with the xml or json contents encapsulated in a 
    /// given data object.
    ///
    /// - Parameter data: XML or JSON data
    public init(data: Data) {
        self.data = data
    }
    
    /// Initializes the parser with the XML contents encapsulated in a
    /// given InputStream.
    ///
    /// - Parameter xmlStream: An InputStream that yields XML data.
    public init(xmlStream: InputStream) {
        self.xmlStream = xmlStream
    }
    
    /// Starts parsing the feed.
    ///
    /// - Returns: The parsed `Result`.
    public func parse() -> Result<Feed, ParserError> {
        
        var lastModified: Date?
        
        if let url = url {
            // The `Data(contentsOf:)` initializer doesn't handle the `feed` URI scheme. As such,
            // it's sanitized first, in case it's in fact a `feed` scheme.
            guard let sanitizedSchemeUrl = url.replacing(scheme: "feed", with: "http") else {
                return .failure(.internalError(reason: "Failed url sanitizing."))
            }

            do {
                if url.isSkySport {
                    let download = try downloadWithLastModified(from: sanitizedSchemeUrl)
                    data = try convertToUTF8(data: download.data, from: url)
                    lastModified = download.lastModified
                } else {
                    data = try Data(contentsOf: sanitizedSchemeUrl)
                }
            } catch {
                return .failure(.internalError(reason: error.localizedDescription))
            }
        }
        
        if let data = data {
            guard let feedDataType = FeedDataType(data: data) else {
                return .failure(.feedNotFound)
            }
            switch feedDataType {
            case .json: parser = JSONFeedParser(data: data)
            case .xml:  parser = XMLFeedParser(data: data.droppingLeadingWhitespace())
            }
            let result = parser!.parse()
            if let url = url, url.isSkySport, case .success(.rss(let feed)) = result {
                feed.correctSkySportDates(lastModified: lastModified)
            }
            return result
        }
        
        if let xmlStream = xmlStream {
            parser = XMLFeedParser(stream: xmlStream)
            return parser!.parse()
        }
        
        return .failure(.internalError(reason: "Fatal error. Unable to parse from the initialized state."))
        
    }
    
    /// Starts parsing the feed asynchronously. Parsing runs by default on the
    /// global queue. You are responsible to manually bring the result closure
    /// to whichever queue is apropriate, if any.
    ///
    /// Usually to the Main queue if UI Updates are needed.
    ///
    ///     DispatchQueue.main.async {
    ///         // UI Updates
    ///     }
    ///
    /// - Parameters:
    ///   - queue: The queue on which the completion handler is dispatched.
    ///   - result: The parsed `Result`.
    public func parseAsync(
        queue: DispatchQueue = DispatchQueue.global(),
        result: @escaping (Result<Feed, ParserError>) -> Void)
    {
        queue.async {
            result(self.parse())
        }
    }
    /// Starts parsing the feed asynchronously. Parsing runs by default on the
    /// global queue.
    /// - Parameters:
    ///   - queue: The queue on which the completion handler is dispatched.
    /// - Returns: The parsed `Result`
    @available(swift 5.5)
    @available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
    public func parseAsync(
        queue: DispatchQueue = DispatchQueue.global()
    ) async throws -> Feed {
        try await withCheckedThrowingContinuation { continuation in
            parseAsync(queue: queue) { result in
                continuation.resume(with: result)
            }
        }
    }
    
    /// Stops parsing XML feeds.
    public func abortParsing() {
        guard let xmlFeedParser = parser as? XMLFeedParser else { return }
        xmlFeedParser.xmlParser.abortParsing()
    }
    
    /// Downloads the content of the given URL along with its `Last-Modified` date, which `Data(contentsOf:)`
    /// doesn't provide. Like `Data(contentsOf:)`, it blocks the current thread.
    private func downloadWithLastModified(from url: URL) throws -> (data: Data, lastModified: Date?) {
        var result: Result<(data: Data, lastModified: Date?), Error> = .failure(URLError(.unknown))
        let semaphore = DispatchSemaphore(value: 0)
        
        URLSession.shared.dataTask(with: url) { data, response, error in
            defer { semaphore.signal() }
            if let error = error {
                result = .failure(error)
                return
            }
            guard let data = data, let response = response as? HTTPURLResponse, 200..<300 ~= response.statusCode else {
                result = .failure(URLError(.badServerResponse))
                return
            }
            let header = response.allHeaderFields.first {
                ($0.key as? String)?.caseInsensitiveCompare("Last-Modified") == .orderedSame
            }
            result = .success((data, (header?.value as? String)?.toDate(from: .rfc822)))
        }.resume()
        
        semaphore.wait()
        return try result.get()
    }
    
    private func convertToUTF8(data: Data?, from url: URL) throws -> Data {
        guard let data = data else {
            throw NSError(
                domain: "EncodingError",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Data is nil"]
            )
        }
        
        var convertedString: String?
                
        if let string = String(data: data, encoding: .utf8) {
            convertedString = string
        }
        
        guard var string = convertedString else {
            throw NSError(
                domain: "EncodingError",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Unable to decode data with any supported encoding"]
            )
        }
        
        string = cleanXMLString(string)
        
        guard let utf8Data = string.data(using: .utf8) else {
            throw NSError(
                domain: "EncodingError",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to convert string to UTF-8"]
            )
        }
        
        return utf8Data
    }
    
    private func cleanXMLString(_ string: String) -> String {
        var cleanedString = string
        let invalidXMLCharacters = CharacterSet(
            charactersIn: "\u{00}\u{01}\u{02}\u{03}\u{04}\u{05}\u{06}\u{07}\u{08}\u{0B}\u{0C}\u{0E}\u{0F}" + "\u{10}\u{11}\u{12}\u{13}\u{14}\u{15}\u{16}\u{17}\u{18}\u{19}\u{1A}\u{1B}\u{1C}\u{1D}\u{1E}\u{1F}"
        )
        cleanedString = cleanedString.components(separatedBy: invalidXMLCharacters).joined()
        return cleanedString
    }
}

extension Data {
    
    /// Some feeds (e.g. Eurohoops) start with an empty line, but `XMLParser` fails when anything
    /// comes before the XML declaration.
    func droppingLeadingWhitespace() -> Data {
        let whitespace: Set<UInt8> = [0x09, 0x0A, 0x0D, 0x20]
        guard let first = first, whitespace.contains(first) else { return self }
        return Data(drop(while: { whitespace.contains($0) }))
    }
    
}

extension URL {
    
    var isSkySport: Bool {
        return host?.contains("sport.sky") == true
    }
    
}

extension RSSFeed {
    
    /// Sky Sport writes the Italian local time in its dates but labels it as GMT, so they are one hour
    /// ahead in winter and two in summer.
    ///
    /// The dates are left as they are once Sky Sport fixes them, that is when `lastBuildDate` is no longer
    /// ahead of the server's `Last-Modified` date.
    ///
    /// - Parameter lastModified: The `Last-Modified` date of the feed, if known.
    func correctSkySportDates(lastModified: Date?) {
        if let lastBuildDate = lastBuildDate, let lastModified = lastModified,
           lastBuildDate.timeIntervalSince(lastModified) < 30 * 60 {
            return
        }
        guard let italianTimeZone = TimeZone(identifier: "Europe/Rome") else { return }
        pubDate = pubDate?.readingGMTTime(in: italianTimeZone)
        lastBuildDate = lastBuildDate?.readingGMTTime(in: italianTimeZone)
        items?.forEach { $0.pubDate = $0.pubDate?.readingGMTTime(in: italianTimeZone) }
    }
    
}

extension Date {
    
    /// Returns the date that shows, in the given time zone, the same day and time that this one shows in GMT.
    func readingGMTTime(in timeZone: TimeZone) -> Date? {
        guard let gmt = TimeZone(secondsFromGMT: 0) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = gmt
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: self)
        calendar.timeZone = timeZone
        return calendar.date(from: components)
    }
    
}
