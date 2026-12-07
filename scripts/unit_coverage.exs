# Run with MIX_ENV=test mix run --no-start scripts/unit_coverage.exs REPORT [MINIMUM_PERCENT]
{report, minimum} =
  case System.argv() do
    [report] -> {report, nil}
    [report, minimum] -> {report, String.to_integer(minimum)}
    _ -> raise ArgumentError, "expected REPORT [MINIMUM_PERCENT]"
  end

%{"source_files" => files} = report |> File.read!() |> Jason.decode!()

coverage =
  Map.new(files, fn %{"name" => path, "coverage" => coverage} ->
    {Path.relative_to_cwd(path), coverage}
  end)

# Use the checked-in source list even if the runner has leftover files.
{tracked, 0} = System.cmd("git", ["ls-files", "-z", "--", "lib"])
sources = tracked |> String.split(<<0>>, trim: true) |> Enum.filter(&String.ends_with?(&1, ".ex"))

results =
  for namespace <- ~w(jidoka jidoka_admin jidoka_link jidoka_web) do
    root = "lib/#{namespace}"
    expected = Enum.filter(sources, &(&1 == root <> ".ex" or String.starts_with?(&1, root <> "/")))

    {covered, executable} =
      for path <- expected,
          hits <- Map.fetch!(coverage, path),
          is_integer(hits),
          reduce: {0, 0} do
        {covered, executable} -> {covered + min(hits, 1), executable + 1}
      end

    if executable == 0, do: raise("No executable lines for #{namespace}")

    percent = :erlang.float_to_binary(100 * covered / executable, decimals: 2)
    IO.puts("#{namespace}  #{covered}/#{executable}  #{percent}%")
    {namespace, covered, executable}
  end

if minimum do
  below =
    for {namespace, covered, executable} <- results,
        100 * covered < minimum * executable,
        do: namespace

  if below != [] do
    IO.puts(:stderr, "Below #{minimum}% unit coverage: #{Enum.join(below, ", ")}")
    System.halt(1)
  end
end
