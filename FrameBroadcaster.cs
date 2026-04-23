using System.Runtime.CompilerServices;

namespace CampiStream;

/// <summary>
/// Fan-out broadcaster that keeps only the latest JPEG frame.
/// Slow subscribers naturally drop intermediate frames instead of queuing memory.
/// </summary>
public sealed class FrameBroadcaster
{
    private volatile TaskCompletionSource<byte[]> _next =
        new(TaskCreationOptions.RunContinuationsAsynchronously);

    private byte[]? _latest;
    private long _framesPublished;

    public byte[]? LatestFrame => _latest;
    public long FramesPublished => Interlocked.Read(ref _framesPublished);

    public void Publish(byte[] frame)
    {
        _latest = frame;
        Interlocked.Increment(ref _framesPublished);

        var fresh = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        var old = Interlocked.Exchange(ref _next, fresh);
        old.TrySetResult(frame);
    }

    public async IAsyncEnumerable<byte[]> SubscribeAsync(
        [EnumeratorCancellation] CancellationToken ct)
    {
        if (_latest is { Length: > 0 } seed)
        {
            yield return seed;
        }

        while (!ct.IsCancellationRequested)
        {
            var waiter = _next;
            byte[] frame;
            try
            {
                frame = await waiter.Task.WaitAsync(ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                yield break;
            }

            yield return frame;
        }
    }
}
