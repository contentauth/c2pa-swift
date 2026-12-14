// This file is licensed to you under the Apache License, Version 2.0
// (http://www.apache.org/licenses/LICENSE-2.0) or the MIT license
// (http://opensource.org/licenses/MIT), at your option.
//
// Unless required by applicable law or agreed to in writing, this software is
// distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS OF
// ANY KIND, either express or implied. See the LICENSE-MIT and LICENSE-APACHE
// files for the specific language governing permissions and limitations under
// each license.
//
//  Stream.swift
//

import C2PAC
import Foundation

/// Options for configuring stream read/write capabilities.
public struct StreamOptions: OptionSet, Sendable {
    public let rawValue: UInt8

    /// The stream supports read operations.
    public static let read = StreamOptions(rawValue: 1 << 0)

    /// The stream supports write operations.
    public static let write = StreamOptions(rawValue: 1 << 1)

    public init(rawValue: UInt8) { self.rawValue = rawValue }
}

/// A generic stream abstraction for reading and writing C2PA data.
///
/// `Stream` provides a flexible interface for I/O operations with C2PA libraries,
/// supporting both file-based and in-memory streaming. It bridges Swift's native
/// I/O mechanisms with the underlying C API.
///
/// ## Topics
///
/// ### Creating Streams
/// - ``init(read:seek:write:flush:)``
/// - ``init(data:)``
/// - ``init(writeTo:)``
/// - ``init(update:)``
/// - ``init(readFrom:)``
///
/// ### Stream Callbacks
/// - ``Reader``
/// - ``Seeker``
/// - ``Writer``
/// - ``Flusher``
///
/// ## Examples
///
/// ### File-based Stream
///
/// ```swift
/// let stream = try Stream(readFrom: fileURL)
/// ```
///
/// ### In-memory Stream
///
/// ```swift
/// let data = Data(/* ... */)
/// let stream = try Stream(data: data)
/// ```
///
/// ### Custom Stream
///
/// ```swift
/// var buffer = Data()
/// let stream = try Stream(
///     write: { pointer, count in
///         let data = Data(bytes: pointer, count: count)
///         buffer.append(data)
///         return count
///     }
/// )
/// ```
///
/// - Note: Foundation declares a `Stream` as well. In a file that imports both, write
///   `C2PA::Stream` where the type is named, for example in an annotation or a signature.
///   `C2PA.Stream` does not work there, because the module also contains a type named `C2PA`.
///
/// - SeeAlso: ``Reader``, ``Builder``
@safe
public final class Stream {
    /// A closure that reads data from the stream into a buffer.
    ///
    /// - Parameters:
    ///   - buffer: The buffer to read data into.
    ///   - count: The number of bytes to read.
    /// - Returns: The number of bytes actually read, or -1 on error.
    public typealias Reader = (_ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int

    /// A closure that seeks to a position in the stream.
    ///
    /// - Parameters:
    ///   - offset: The offset to seek to.
    ///   - origin: The origin for the seek operation (start, current, or end).
    /// - Returns: The new position in the stream, or -1 on error.
    public typealias Seeker = (_ offset: Int, _ origin: C2paSeekMode) -> Int

    /// A closure that writes data from a buffer to the stream.
    ///
    /// - Parameters:
    ///   - buffer: The buffer containing data to write.
    ///   - count: The number of bytes to write.
    /// - Returns: The number of bytes actually written, or -1 on error.
    public typealias Writer = (_ buffer: UnsafeRawPointer, _ count: Int) -> Int

    /// A closure that flushes any buffered data to the stream.
    ///
    /// - Returns: 0 on success, or -1 on error.
    public typealias Flusher = () -> Int

    // Safe to hold: the pointers these closures take only exist while one is being called.
    @safe
    private final class StreamProvider {
        let r: Reader?
        let s: Seeker?
        let w: Writer?
        let f: Flusher?
        // Also store the FileHandle Box if created by Stream(readFrom:) and others
        // to ensure its lifetime is tied to the Stream object itself.
        var fileHandleBox: AnyObject?

        init(r: Reader?, s: Seeker?, w: Writer?, f: Flusher?, fileHandleBox: AnyObject? = nil) {
            unsafe self.r = unsafe r
            self.s = s
            unsafe self.w = unsafe w
            self.f = f
            self.fileHandleBox = fileHandleBox
        }
    }

    private static let cRead: ReadCallback = { ctx, data, len in
        guard let ctx = unsafe ctx, let data = unsafe data else { return -1 }
        let b = unsafe Unmanaged<StreamProvider>.fromOpaque(ctx).takeUnretainedValue()
        guard let r = unsafe b.r else { return -1 }
        return unsafe r(data, Int(len))
    }

    private static let cSeek: SeekCallback = { ctx, off, mode in
        guard let ctx = unsafe ctx else { return -1 }
        let b = unsafe Unmanaged<StreamProvider>.fromOpaque(ctx).takeUnretainedValue()
        guard let s = b.s else { return -1 }
        return s(Int(off), mode)
    }

    private static let cWrite: WriteCallback = { ctx, data, len in
        guard let ctx = unsafe ctx, let data = unsafe data else { return -1 }
        let b = unsafe Unmanaged<StreamProvider>.fromOpaque(ctx).takeUnretainedValue()
        guard let w = unsafe b.w else { return -1 }
        return unsafe w(data, Int(len))
    }

    private static let cFlush: FlushCallback = { ctx in
        guard let ctx = unsafe ctx else { return -1 }
        let b = unsafe Unmanaged<StreamProvider>.fromOpaque(ctx).takeUnretainedValue()
        return b.f?() ?? 0
    }

    private let streamProviderRef: Unmanaged<StreamProvider>
    private let contextPtr: UnsafeMutablePointer<StreamContext>
    private let streamPtr: UnsafeMutablePointer<C2paStream>

    private init(streamProvider: StreamProvider) {
        unsafe streamProviderRef = unsafe .passRetained(streamProvider)
        unsafe contextPtr = unsafe asStreamCtx(streamProviderRef.toOpaque())

        unsafe streamPtr = unsafe c2pa_create_stream(
            contextPtr,
            streamProvider.r != nil ? Stream.cRead : nil,
            streamProvider.s != nil ? Stream.cSeek : nil,
            streamProvider.w != nil ? Stream.cWrite : nil,
            streamProvider.f != nil ? Stream.cFlush : nil
        )
    }

    /// Creates a custom stream with user-provided callbacks.
    ///
    /// This initializer allows complete control over stream behavior by providing
    /// custom closures for read, seek, write, and flush operations.
    ///
    /// - Parameters:
    ///   - read: Optional closure for reading data.
    ///   - seek: Optional closure for seeking within the stream.
    ///   - write: Optional closure for writing data.
    ///   - flush: Optional closure for flushing buffered data.
    ///
    /// - Throws: ``C2PAError`` if the stream cannot be created.
    ///
    /// ## Example
    ///
    /// ```swift
    /// var buffer = Data()
    /// let stream = try Stream(
    ///     write: { pointer, count in
    ///         let data = Data(bytes: pointer, count: count)
    ///         buffer.append(data)
    ///         return count
    ///     },
    ///     flush: {
    ///         // Perform any necessary flush operations
    ///         return 0
    ///     }
    /// )
    /// ```
    public convenience init(
        read: Reader? = nil,
        seek: Seeker? = nil,
        write: Writer? = nil,
        flush: Flusher? = nil
    ) throws(C2PAError) {
        unsafe self.init(streamProvider: StreamProvider(r: read, s: seek, w: write, f: flush))
    }

    /// Creates a read-only stream from in-memory data.
    ///
    /// This convenience initializer creates a stream that reads from a `Data` object.
    /// The stream supports both reading and seeking, but not writing.
    ///
    /// - Parameter data: The data to read from.
    ///
    /// - Throws: ``C2PAError`` if the stream cannot be created.
    ///
    /// - Note: The data is copied internally, so modifications to the original
    ///   `Data` object after creating the stream will not affect the stream.
    public convenience init(data: Data) throws(C2PAError) {
        var cursor = 0
        let streamProvider = unsafe StreamProvider(
            r: { buffer, count in
                let remain = data.count - cursor
                guard remain > 0 else { return 0 }
                let n = Swift.min(remain, count)
                _ = unsafe data.withUnsafeBytes { // Silence "unused result" warning
                    unsafe memcpy(buffer, $0.baseAddress!.advanced(by: cursor), n)
                }
                cursor += n
                return n
            },
            s: { offset, mode in
                let base: Int
                switch mode {
                case Start: base = 0
                case Current: base = cursor
                case End: base = data.count
                default: return -1
                }
                guard let position = Stream.position(base, offsetBy: offset) else { return -1 }
                cursor = position
                return cursor
            },
            w: nil, f: nil, fileHandleBox: nil
        )
        self.init(streamProvider: streamProvider)
    }

    deinit {
        unsafe c2pa_release_stream(streamPtr)
        unsafe streamProviderRef.release()
    }

    // raw C pointer (internal)
    var rawPtr: UnsafeMutablePointer<C2paStream> { unsafe streamPtr }
}

// MARK: - File-based stream helper ------------------------------------------

public extension Stream {
    /// Fully-featured *read/write* stream backed by a file on disk.
    ///
    /// The wrapper owns the `FileHandle` and closes it automatically via the StreamProvider's ``FileHandleBox``.
    ///
    /// - parameter url: The file to write to. Does not need to exist. Will be overwritten.
    ///
    /// - attention: This will overwrite existing files!
    convenience init(writeTo url: URL) throws {
        try Data().write(to: url, options: .atomic)

        try self.init(.init(forUpdating: url), write: true)
    }

    /// Fully-featured *read/write* stream backed by a file on disk.
    ///
    /// The wrapper owns the `FileHandle` and closes it automatically via the StreamProvider's ``FileHandleBox``.
    ///
    /// - parameter url: The file to write to. Needs to exist.
    ///
    /// - throws: when file does not exist.
    convenience init(update url: URL) throws {
        try self.init(.init(forUpdating: url), write: true)
    }

    /// Fully-featured *read-only* stream backed by a file on disk.
    ///
    /// The wrapper owns the `FileHandle` and closes it automatically via the StreamProvider's ``FileHandleBox``.
    ///
    /// - parameter url: The file to write to. Needs to exist.
    ///
    /// - throws: when file does not exist.
    convenience init(readFrom url: URL) throws {
        try self.init(.init(forReadingFrom: url), write: false)
    }

    private convenience init(_ fh: FileHandle, write: Bool) {
        let fhBox = FileHandleBox(fh)

        let writer: Writer?
        let flusher: Flusher?

        if write {
            unsafe writer = unsafe Stream.writer { try fhBox.fh.write(contentsOf: $0) }
            flusher = Stream.flusher { try fhBox.fh.synchronize() }
        } else {
            unsafe writer = nil
            flusher = nil
        }

        unsafe self.init(streamProvider: .init(
            r: unsafe Stream.reader(fhBox.fh),
            s: Stream.seeker(fhBox.fh),
            w: unsafe writer,
            f: flusher,
            fileHandleBox: fhBox
        ))
    }
}

extension Stream {
    /// Reads a file handle under the ``Reader`` contract: the byte count on success, 0 at the end of the
    /// file, -1 on failure.
    static func reader(_ handle: FileHandle) -> Reader {
        return { buffer, count in
            do {
                guard let data = try handle.read(upToCount: count) else { return 0 }

                unsafe data.copyBytes(
                    to: buffer.assumingMemoryBound(to: UInt8.self),
                    count: data.count
                )

                return data.count
            } catch {
                return -1
            }
        }
    }

    /// Seeks a file handle under the ``Seeker`` contract: the new position on success, -1 on failure.
    static func seeker(_ handle: FileHandle) -> Seeker {
        return { offset, mode in
            do {
                let base: UInt64

                switch mode {
                case Start: base = 0
                case Current: base = try handle.offset()
                case End: base = try handle.seekToEnd()
                default: return -1
                }

                guard let base = Int(exactly: base), let target = position(base, offsetBy: offset) else {
                    return -1
                }

                try handle.seek(toOffset: UInt64(target))

                return target
            } catch {
                return -1
            }
        }
    }

    /// The position `offset` bytes from `base`, no earlier than the start of the stream, or `nil` when it
    /// does not fit in an `Int`.
    static func position(_ base: Int, offsetBy offset: Int) -> Int? {
        let (position, overflow) = base.addingReportingOverflow(offset)

        return overflow ? nil : max(0, position)
    }

    /// Adapts a throwing write to the ``Writer`` contract: the byte count on success, -1 on failure.
    static func writer(_ write: @escaping (Data) throws -> Void) -> Writer {
        return { buffer, count in
            do {
                try unsafe write(Data(bytes: buffer, count: count))

                return count
            } catch {
                return -1
            }
        }
    }

    /// Adapts a throwing synchronize to the ``Flusher`` contract: 0 on success, -1 on failure.
    static func flusher(_ synchronize: @escaping () throws -> Void) -> Flusher {
        return {
            do {
                try synchronize()

                return 0
            } catch {
                return -1
            }
        }
    }
}

/// Box to manage FileHandle lifetime, will be stored in the ``StreamProvider``.
final class FileHandleBox {
    let fh: FileHandle

    init(_ fh: FileHandle) {
        self.fh = fh
    }

    deinit {
        try? fh.close()
    }
}
