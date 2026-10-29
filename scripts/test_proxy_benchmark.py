import argparse
from pathlib import Path
import re
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--derived-data", required=True, type=Path)
    parser.add_argument("--source-ref", help="Compare behavior with a local Git revision.")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    products = args.derived_data / "Build/Products/Release"
    dependency = products / "SwiftyJSON.o"
    if not dependency.is_file():
        parser.error("Build the arm64 app with this DerivedData directory first.")

    def source(path):
        if args.source_ref:
            return subprocess.check_output(
                ["git", "show", f"{args.source_ref}:{path}"], cwd=repo, text=True
            )
        return (repo / path).read_text()

    with tempfile.TemporaryDirectory(prefix="clashx-benchmark-test-") as temporary:
        root = Path(temporary)
        models = []
        for filename in ["ClashProxy.swift", "ClashProvider.swift"]:
            path = root / filename
            path.write_text(source(f"ClashX/Models/{filename}"))
            models.append(str(path))

        menu = source("ClashX/Views/ProxyGroupSpeedTestMenuItem.swift")
        method = re.search(
            r"    func (currentBenchmark|currentProxyGroup)\(\).*?\n    }\n",
            menu, re.DOTALL,
        )
        if not method:
            raise RuntimeError("Cannot locate the production benchmark context method.")
        probe = root / "MenuProbe.swift"
        probe.write_text(
            "import Cocoa\nfinal class MenuProbe {\n"
            "let proxyGroup: ClashProxy\n"
            "init(_ group: ClashProxy) { proxyGroup = group }\n"
            + method.group() + "}\n"
        )
        tests = (repo / "scripts/proxy_benchmark_tests.swift").read_text()
        if method.group(1) == "currentBenchmark":
            snapshot = """
            let benchmark = await menu.currentBenchmark()
            ApiRequest.cache = makeResponse()
            check(benchmark.group.enclosingResp == nil, "response cache was replaced")
            check(benchmark.url == urlA, "snapshot retains inherited URL")
            check(benchmark.expectedStatus == "204", "snapshot retains inherited status")
            """
        else:
            snapshot = """
            let group = await menu.currentProxyGroup()
            ApiRequest.cache = makeResponse()
            check(group.enclosingResp == nil, "response cache was replaced")
            check(group.displayTestUrl == urlA, "snapshot retains inherited URL")
            check(group.displayExpectedStatus == "204", "snapshot retains inherited status")
            """
        fixture = root / "BenchmarkTests.swift"
        fixture.write_text(tests.replace("// SNAPSHOT_CHECK", snapshot))
        executable = root / "benchmark-tests"
        subprocess.run([
            "swiftc", "-swift-version", "5", "-parse-as-library", "-I", str(products),
            *models, str(probe), str(fixture), str(dependency), "-o", str(executable),
        ], check=True)
        raise SystemExit(subprocess.run([str(executable)]).returncode)


if __name__ == "__main__":
    main()
