defmodule AshJourneys.RasterTest do
  use ExUnit.Case, async: true

  alias AshJourneys.{Lock, Raster}
  alias AshJourneys.Test.Runs

  @fixtures Path.expand("../fixtures/raster", __DIR__)

  # Raster hashes computed independently with Pillow 12.3:
  #   sha256(struct.pack(">II", w, h) + Image.open(f).convert("RGBA").tobytes())
  # The files are Pillow's own optimised encodings, which use row filters 1-4.
  @pillow %{
    "rgba.png" => {61, 37, "802cd8cdf035666529d9539b6c31f3ee8257cddc23f89e4209ed68069a6ef9b1"},
    "rgb.png" => {61, 37, "81d55561fe47c66d97e5d9318a64bfaa1efa695a72f8e7e401c47cb053b7f7ac"},
    "stripes.png" => {53, 29, "2c790a0c9d9b233301112d6ba5f373a17ad540be3ab7e028f9ba3e3b9130cadd"}
  }

  describe "measure/1" do
    test "gives the size and raster hash of the bytes, the second time too" do
      for {file, {width, height, hash}} <- @pillow, _time <- 1..2 do
        assert Raster.measure(File.read!(Path.join(@fixtures, file))) ==
                 {:ok, %{width: width, height: height, raster_sha256: hash}}
      end
    end

    test "other bytes are measured as themselves, and refused ones are refused each time" do
      bytes = Runs.raster(7, 3) |> Raster.encode()
      assert {:ok, %{width: 7, height: 3}} = Raster.measure(bytes)
      <<head::binary-size(40), byte, rest::binary>> = bytes
      changed = <<head::binary, Bitwise.bxor(byte, 1), rest::binary>>

      for _time <- 1..2 do
        assert {:error, _} = refused = Raster.measure(changed)
        assert refused == Raster.decode(changed)
      end

      assert {:ok, %{width: 7, height: 3}} = Raster.measure(bytes)
    end
  end

  describe "decode/1 and hash/1" do
    for {file, {width, height, hash}} <- @pillow do
      test "#{file} decodes to the raster Pillow decodes" do
        {:ok, raster} = Raster.decode(File.read!(Path.join(@fixtures, unquote(file))))
        assert {raster.width, raster.height} == {unquote(width), unquote(height)}
        assert byte_size(raster.rgba) == unquote(width * height * 4)
        assert Raster.hash(raster) == unquote(hash)
      end
    end

    test "an RGB image gets an opaque alpha" do
      {:ok, raster} = Raster.decode(File.read!(Path.join(@fixtures, "rgb.png")))
      assert for(<<_r, _g, _b, a <- raster.rgba>>, uniq: true, do: a) == [255]
    end

    test "the hash covers the dimensions, not only the pixels" do
      wide = Runs.raster(4, 1)
      tall = Runs.raster(1, 4)
      assert wide.rgba == tall.rgba
      refute Raster.hash(wide) == Raster.hash(tall)
    end

    test "encode/1 round-trips, and its bytes differ from another encoder's for the same pixels" do
      {:ok, raster} = Raster.decode(File.read!(Path.join(@fixtures, "rgba.png")))
      png = Raster.encode(raster)
      assert {:ok, ^raster} = Raster.decode(png)
      refute png == File.read!(Path.join(@fixtures, "rgba.png"))
    end
  end

  describe "decode/1 refuses" do
    setup do
      %{png: Raster.encode(Runs.raster(3, 2))}
    end

    test "bytes that are not a PNG" do
      assert {:error, "not a PNG"} = Raster.decode("GIF89a")
      assert {:error, "not a PNG"} = Raster.decode(<<>>)
    end

    test "a chunk whose checksum fails", %{png: png} do
      <<head::binary-size(30), byte, rest::binary>> = png

      assert {:error, "the IHDR chunk fails its checksum"} =
               Raster.decode(<<head::binary, Bitwise.bxor(byte, 1), rest::binary>>)
    end

    test "a truncated file", %{png: png} do
      assert {:error, "the PNG is truncated"} =
               Raster.decode(binary_part(png, 0, byte_size(png) - 6))
    end

    test "colour types and depths a browser screenshot does not use" do
      for {depth, colour, interlace} <- [{16, 6, 0}, {8, 3, 0}, {8, 0, 0}, {8, 6, 1}] do
        png =
          png([
            {"IHDR", <<2::32, 2::32, depth, colour, 0, 0, interlace>>},
            {"IDAT", :zlib.compress(<<0>>)}
          ])

        assert {:error, "unsupported PNG" <> _} = Raster.decode(png)
      end
    end

    test "image data that inflates to more than the header promises" do
      bomb = :zlib.compress(:binary.copy(<<0>>, 10_000_000))
      png = png([{"IHDR", <<2::32, 2::32, 8, 6, 0, 0, 0>>}, {"IDAT", bomb}])
      assert {:error, "the PNG's image data is larger than its header says"} = Raster.decode(png)
    end

    test "image data that inflates to less than the header promises" do
      png =
        png([{"IHDR", <<2::32, 2::32, 8, 6, 0, 0, 0>>}, {"IDAT", :zlib.compress(<<0, 1, 2>>)}])

      assert {:error, "the PNG's image data is smaller than its header says"} = Raster.decode(png)
    end

    test "image data that is not zlib" do
      png = png([{"IHDR", <<2::32, 2::32, 8, 6, 0, 0, 0>>}, {"IDAT", "not zlib at all"}])
      assert {:error, "the PNG's image data does not inflate"} = Raster.decode(png)
    end

    test "no image data, or no header first" do
      assert {:error, "the PNG has no image data"} =
               Raster.decode(png([{"IHDR", <<2::32, 2::32, 8, 6, 0, 0, 0>>}]))

      assert {:error, "the PNG has no IHDR chunk first"} =
               Raster.decode(png([{"IDAT", :zlib.compress(<<0>>)}]))
    end

    test "an unknown row filter" do
      rows = <<5, 0, 0, 0, 0>>
      png = png([{"IHDR", <<1::32, 1::32, 8, 6, 0, 0, 0>>}, {"IDAT", :zlib.compress(rows)}])
      assert {:error, "the PNG uses an unknown row filter 5"} = Raster.decode(png)
    end
  end

  describe "diff/2 and within?/2" do
    @tolerance Lock.default_tolerance()

    test "identical rasters differ in nothing" do
      raster = Runs.raster()
      assert Raster.diff(raster, raster) == %{pixels: 0, max_delta: 0, bbox: nil}
      assert Raster.within?(Raster.diff(raster, raster), @tolerance)
    end

    test "counts differing pixels, the largest channel delta and their box" do
      base = Runs.raster()
      wobble = Runs.raster(40, 30, [{3, 5, <<20, 40, 95, 255>>}, {10, 7, <<30, 40, 60, 255>>}])

      assert Raster.diff(base, wobble) == %{
               pixels: 2,
               max_delta: 35,
               bbox: %{x: 3, y: 5, width: 8, height: 3}
             }
    end

    test "the rasterizer's jitter a long-lived page shows is within the tolerance" do
      # Measured on keystone's contract page (Chromium headless-shell 1254):
      # two pill chips' caps, 81 antialiased pixels in one 31x72 box, every
      # channel off by at most 3, whichever way the session rasterized them.
      base = Runs.raster(40, 30)

      wobble =
        Runs.raster(
          40,
          30,
          for {x, y} <- for(x <- 0..39, y <- 0..19, rem(x * 7 + y * 3, 9) == 0, do: {x, y}) do
            {x, y, <<20 + rem(x + y, 3) + 1, 40, 60, 255>>}
          end
        )

      assert %{pixels: pixels, max_delta: max_delta} = diff = Raster.diff(base, wobble)
      assert pixels in 1..@tolerance.pixels
      assert max_delta in 1..@tolerance.channel_delta
      assert Raster.within?(diff, @tolerance)
    end

    test "a one-pixel layout shift is a change, at any pixel count" do
      # A dark bar drawn one pixel to the right: its whole edge moves, so the
      # pixels it leaves and enters are off by the full contrast, far past the
      # delta bound, however few of them there are.
      page = <<240, 240, 240, 255>>
      bar = for(y <- 0..29, do: {10, y, <<20, 40, 60, 255>>})
      base = Runs.raster(40, 30, bar, page)
      shifted = Runs.raster(40, 30, for({x, y, c} <- bar, do: {x + 1, y, c}), page)

      assert %{pixels: 60, max_delta: max_delta} = diff = Raster.diff(base, shifted)
      assert max_delta > @tolerance.channel_delta
      refute Raster.within?(diff, @tolerance)
    end

    test "a colour change is a change, at any pixel count" do
      # A chip of 144 pixels - well inside the pixel bound - repainted a count
      # of red further than the tolerance allows anywhere: a shade a viewer can
      # tell apart, however few pixels it covers. The channel bound fails it,
      # and would even with no pixel bound at all.
      base = Runs.raster(40, 30, [], <<238, 217, 109, 255>>)

      chip =
        Runs.raster(
          40,
          30,
          for(x <- 10..21, y <- 4..15, do: {x, y, <<243, 217, 109, 255>>}),
          <<238, 217, 109, 255>>
        )

      assert %{pixels: 144, max_delta: 5} = diff = Raster.diff(base, chip)
      refute Raster.within?(diff, @tolerance)
      refute Raster.within?(diff, %{@tolerance | pixels: 1_000_000})
    end

    test "a 193rd pixel, or a delta of 5, is a change" do
      base = Runs.raster(200, 2)

      too_many =
        Runs.raster(200, 2, for(x <- 0..@tolerance.pixels, do: {x, 0, <<21, 40, 60, 255>>}))

      too_far = Runs.raster(200, 2, [{0, 0, <<25, 40, 60, 255>>}])
      alpha = Runs.raster(200, 2, [{0, 0, <<20, 40, 60, 0>>}])

      refute Raster.within?(Raster.diff(base, too_many), @tolerance)
      refute Raster.within?(Raster.diff(base, too_far), @tolerance)
      refute Raster.within?(Raster.diff(base, alpha), @tolerance)
    end

    test "rasters of different sizes are compared no further and never within a tolerance" do
      diff = Raster.diff(Runs.raster(40, 30), Runs.raster(40, 31))
      assert diff == %{size: {{40, 30}, {40, 31}}}
      refute Raster.within?(diff, %{pixels: 1_000_000, channel_delta: 255})
    end
  end

  describe "side_by_side/2" do
    test "puts before, after and the marked difference in one raster" do
      before = Runs.raster(4, 2)
      after_ = Runs.raster(4, 2, [{1, 1, <<200, 200, 200, 255>>}])
      image = Raster.side_by_side(before, after_)

      assert {image.width, image.height} == {4 * 3 + 8 * 2, 2}
      # Row 1, third panel (x offset 24): the changed pixel is magenta, the rest dimmed.
      row = binary_part(image.rgba, 1 * image.width * 4 + 24 * 4, 16)
      assert row == <<6, 13, 20, 255, 255, 0, 255, 255, 6, 13, 20, 255, 6, 13, 20, 255>>
      assert {:ok, ^image} = Raster.decode(Raster.encode(image))
    end

    test "pads the shorter panel and leaves out the difference when sizes differ" do
      image = Raster.side_by_side(Runs.raster(4, 2), Runs.raster(5, 3))
      assert {image.width, image.height} == {4 + 8 + 5, 3}
      assert binary_part(image.rgba, 2 * image.width * 4, 4) == <<128, 128, 128, 255>>
    end
  end

  defp png(chunks) do
    IO.iodata_to_binary([
      <<137, 80, 78, 71, 13, 10, 26, 10>>,
      for(
        {type, data} <- chunks ++ [{"IEND", <<>>}],
        do: [<<byte_size(data)::32>>, type, data, <<:erlang.crc32([type, data])::32>>]
      )
    ])
  end
end
