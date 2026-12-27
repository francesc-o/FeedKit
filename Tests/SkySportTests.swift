//
//  SkySportTests.swift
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

import XCTest
@testable import FeedKit

class SkySportTests: BaseTestCase {
    
    private let url = URL(string: "https://sport.sky.it/rss/sport_basket.xml")!
    
    override func setUp() {
        super.setUp()
        URLProtocol.registerClass(StubURLProtocol.self)
    }
    
    override func tearDown() {
        URLProtocol.unregisterClass(StubURLProtocol.self)
        StubURLProtocol.stub = nil
        super.tearDown()
    }
    
    func testDatesAreCorrectedInWinter() throws {
        
        // Given
        stub(lastBuildDate: "Sun, 27 Dec 2026 15:19:54 GMT", pubDate: "dom, 27 dic 2026 15:09:53 GMT",
             lastModified: "Sun, 27 Dec 2026 14:19:54 GMT")
        
        // When
        let feed = try XCTUnwrap(FeedParser(URL: url).parse().get().rssFeed)
        
        // Then
        XCTAssertEqual(feed.lastBuildDate, date("Sun, 27 Dec 2026 14:19:54 GMT"))
        XCTAssertEqual(feed.items?.first?.pubDate, date("Sun, 27 Dec 2026 14:09:53 GMT"))
        
    }
    
    func testDatesAreCorrectedInSummer() throws {
        
        // Given
        stub(lastBuildDate: "Thu, 05 Sep 2024 16:20:40 GMT", pubDate: "gio, 05 set 2024 11:30:00 GMT",
             lastModified: "Thu, 05 Sep 2024 14:20:40 GMT")
        
        // When
        let feed = try XCTUnwrap(FeedParser(URL: url).parse().get().rssFeed)
        
        // Then
        XCTAssertEqual(feed.lastBuildDate, date("Thu, 05 Sep 2024 14:20:40 GMT"))
        XCTAssertEqual(feed.items?.first?.pubDate, date("Thu, 05 Sep 2024 09:30:00 GMT"))
        
    }
    
    func testDatesAreKeptOnceSkySportFixesThem() throws {
        
        // The file can reach the server a little after the feed was built.
        for lastModified in ["Sun, 27 Dec 2026 14:19:54 GMT", "Sun, 27 Dec 2026 14:21:10 GMT"] {
            // Given
            stub(lastBuildDate: "Sun, 27 Dec 2026 14:19:54 GMT", pubDate: "dom, 27 dic 2026 14:09:53 GMT",
                 lastModified: lastModified)
            
            // When
            let feed = try XCTUnwrap(FeedParser(URL: url).parse().get().rssFeed)
            
            // Then
            XCTAssertEqual(feed.lastBuildDate, date("Sun, 27 Dec 2026 14:19:54 GMT"))
            XCTAssertEqual(feed.items?.first?.pubDate, date("Sun, 27 Dec 2026 14:09:53 GMT"))
        }
        
    }
    
    func testDatesAreCorrectedWhenTheCheckIsNotPossible() throws {
        
        // Given
        stub(lastBuildDate: "Sun, 27 Dec 2026 15:19:54 GMT", pubDate: "dom, 27 dic 2026 15:09:53 GMT",
             lastModified: nil)
        
        // When
        let feed = try XCTUnwrap(FeedParser(URL: url).parse().get().rssFeed)
        
        // Then
        XCTAssertEqual(feed.items?.first?.pubDate, date("Sun, 27 Dec 2026 14:09:53 GMT"))
        
    }
    
    func testServerErrorIsAFailure() {
        
        // Given
        StubURLProtocol.stub = (404, [:], Data("<html></html>".utf8))
        
        // Then
        XCTAssertThrowsError(try FeedParser(URL: url).parse().get())
        
    }
    
    func testSkySportURL() throws {
        
        XCTAssertTrue(url.isSkySport)
        XCTAssertTrue(try XCTUnwrap(URL(string: "feed://sport.sky.it/rss/sport.xml#nba")).isSkySport)
        XCTAssertFalse(try XCTUnwrap(URL(string: "https://eurohoops.net/en/feed")).isSkySport)
        
    }
    
    // MARK: - Helpers
    
    private func date(_ string: String) -> Date? {
        return string.toDate(from: .rfc822)
    }
    
    private func stub(lastBuildDate: String, pubDate: String, lastModified: String?) {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel><lastBuildDate>\(lastBuildDate)</lastBuildDate>
        <item><title>Title</title><pubDate>\(pubDate)</pubDate></item></channel></rss>
        """
        // HTTP/2 servers send lowercase header names.
        let headers = lastModified.map { ["last-modified": $0] } ?? [:]
        StubURLProtocol.stub = (200, headers, Data(xml.utf8))
    }
    
}

/// Answers every request with `stub`, without using the network.
private class StubURLProtocol: URLProtocol {
    
    static var stub: (statusCode: Int, headers: [String: String], data: Data)?
    
    override class func canInit(with request: URLRequest) -> Bool {
        return stub != nil
    }
    
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }
    
    override func startLoading() {
        guard let stub = StubURLProtocol.stub, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: stub.statusCode, httpVersion: "HTTP/2", headerFields: stub.headers)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    
    override func stopLoading() {}
    
}
