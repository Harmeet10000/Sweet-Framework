from sweet.client import HTTPClient, ClientConfig
from sweet.logging import Logger, LogConfig, InfoLevel


def run_benchmark() raises Error:
    var client = HTTPClient(ClientConfig(enable_pipelining=True, max_pipelined_requests=4))
    var logger = Logger(InfoLevel(), LogConfig())

    for i in range(10):
        var response = client.get_response("http://localhost:8000/bench-" + String(i))
        var fields = Dict[String, String]()
        fields["iteration"] = String(i)
        fields["status"] = String(response.status)
        logger.log(InfoLevel(), "benchmark-iteration", fields)

    logger.flush()


def main() raises:
    # Mojo 1.2: main() may only raise the builtin Error, so the sweet
    # Error raised by the framework is converted to its message here.
    try:
        run_benchmark()
    except e:
        raise String(e)
