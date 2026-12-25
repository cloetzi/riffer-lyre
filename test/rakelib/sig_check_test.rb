# frozen_string_literal: true

require "test_helper"

require_relative "../../rakelib/sig_check"

describe SigCheck do
  describe ".reopened_data_classes" do
    def point = "module Shop\n  class Point < Data\n  end\nend\n"

    def reopened(files) = SigCheck.reopened_data_classes(files)

    def reopen_message(at, data_class: "sig/shop/point.rbs:2")
      "#{at}: declares Shop::Point again, but #{data_class} declares it `< Data`. Steep can't see what a " \
        "reopened `Data.define` record adds: use a plain class instead, frozen when nothing changes, with " \
        "typed readers and a typed `initialize`."
    end

    it "passes a class declared twice that is not a Data class" do
      assert_empty(
        reopened(
          "sig/shop/point.rbs" => "module Shop\n  class Point < Base\n  end\nend\n",
          "sig/shop.rbs" => "class Shop::Point\nend\n"
        )
      )
    end

    it "passes a Data class declared once" do
      assert_empty(reopened("sig/shop/point.rbs" => point))
    end

    it "passes a class of the same name in another namespace" do
      assert_empty(
        reopened(
          "sig/shop/point.rbs" => point,
          "sig/map/point.rbs" => "module Map\n  class Point\n  end\nend\n"
        )
      )
    end

    it "flags a Data class reopened in another file" do
      assert_equal(
        [reopen_message("sig/shop.rbs:1")],
        reopened(
          "sig/shop/point.rbs" => point,
          "sig/shop.rbs" => "class Shop::Point\nend\n"
        )
      )
    end

    it "flags a Data class reopened in the same file" do
      reopening = <<~RBS
        module Shop
          class Point < Data
          end
          class Point
          end
        end
      RBS

      assert_equal(
        [reopen_message("sig/shop/point.rbs:4")],
        reopened("sig/shop/point.rbs" => reopening)
      )
    end

    it "flags a Data class declared again as a module" do
      assert_equal(
        [reopen_message("sig/shop.rbs:1")],
        reopened(
          "sig/shop/point.rbs" => point,
          "sig/shop.rbs" => "module Shop::Point\nend\n"
        )
      )
    end

    it "flags a class declared `< ::Data` by its absolute name" do
      assert_equal(
        [reopen_message("sig/shop.rbs:1", data_class: "sig/shop/point.rbs:1")],
        reopened(
          "sig/shop/point.rbs" => "class Shop::Point < ::Data\nend\n",
          "sig/shop.rbs" => "class ::Shop::Point\nend\n"
        )
      )
    end
  end

  describe ".inline_annotations" do
    def inline(line) = SigCheck.inline_annotations("lib/shop.rb" => "module Shop\n  #{line}\nend\n")

    def inline_message(annotation)
      "lib/shop.rb:2: `#{annotation}` is an inline type annotation, which rubyfmt moves off the code it types: " \
        "declare the type in sig/, or a local variable's with `# @type var name: Type` on the line above it."
    end

    it "passes a Steep annotation, which has a line of its own" do
      assert_empty(inline("# @type var names: Array[String]"))
    end

    it "passes a string that looks like an annotation" do
      assert_empty(inline("NAME = \"#: String\""))
    end

    it "flags an rbs-inline tag" do
      assert_equal([inline_message("# @rbs name: String")], inline("# @rbs name: String"))
    end

    it "flags a trailing type assertion" do
      assert_equal([inline_message("#: Array[String]")], inline("NAMES = [] #: Array[String]"))
    end

    it "flags a trailing type application" do
      assert_equal([inline_message("#[String]")], inline("NAMES = build #[String]"))
    end
  end

  describe ".mismatched_data_members" do
    def mismatched(source, signature)
      SigCheck.mismatched_data_members({"lib/shop.rb" => source}, {"sig/shop.rbs" => signature})
    end

    def point_code = "module Shop\n  Point = Data.define(:x, :y)\nend\n"

    def point_sig(readers: %w[x y], constructor: "(x: Integer, y: Integer) -> instance")
      attributes = readers.map { |name| "    attr_reader #{name}: Integer\n" }.join
      "module Shop\n  class Point < Data\n#{attributes}    def self.new: #{constructor}\n  end\nend\n"
    end

    def mismatch
      [
        "lib/shop.rb:2: Shop::Point has the members x, y, but sig/shop.rbs:2 doesn't declare an `attr_reader` for " \
          "exactly those and a `self.new` that takes exactly those keywords."
      ]
    end

    it "leaves a record with no signature to Steep" do
      assert_empty(mismatched(point_code, "module Shop\nend\n"))
    end

    it "passes a constant that is not a record" do
      assert_empty(mismatched("module Shop\n  Point = Object.new\nend\n", point_sig))
    end

    it "passes a record whose signature declares its members" do
      assert_empty(mismatched(point_code, point_sig))
    end

    it "passes a signature that also types the positional form" do
      constructor = "(x: Integer, y: Integer) -> instance | (Integer x, Integer y) -> instance"

      assert_empty(mismatched(point_code, point_sig(constructor:)))
    end

    it "flags a member the signature has no reader for" do
      assert_equal(mismatch, mismatched(point_code, point_sig(readers: %w[x])))
    end

    it "flags a reader for a member the record no longer has" do
      assert_equal(mismatch, mismatched(point_code, point_sig(readers: %w[x y z])))
    end

    it "flags a constructor that leaves out a member" do
      assert_equal(mismatch, mismatched(point_code, point_sig(constructor: "(x: Integer) -> instance")))
    end

    it "flags a constructor whose parameters are untyped as a whole" do
      assert_equal(mismatch, mismatched(point_code, point_sig(constructor: "(?) -> instance")))
    end

    it "flags a signature with no constructor" do
      signature = "class Shop::Point < Data\n  attr_reader x: Integer\n  attr_reader y: Integer\nend\n"

      assert_equal([mismatch.first.sub("shop.rbs:2", "shop.rbs:1")], mismatched(point_code, signature))
    end
  end

  describe ".shipped_errors" do
    def shipped_errors(shipped, unshipped = "")
      Dir.mktmpdir do |dir|
        loader = RBS::EnvironmentLoader.new
        loader.add(library: "erb")
        File.write(File.join(FileUtils.mkdir_p(File.join(dir, "library")).first, "library.rbs"), unshipped)
        loader.add(path: Pathname(File.join(dir, "library")))
        shipped_path = FileUtils.mkdir_p(File.join(dir, "shipped")).first
        File.write(File.join(shipped_path, "shop.rbs"), shipped)
        SigCheck.shipped_errors(loader, [shipped_path]).map { |error| error.sub(dir, "") }
      end
    end

    it "passes a type from a library the loader brings" do
      assert_empty(shipped_errors("class Shop\n  def render: (ERB template) -> String\nend\n"))
    end

    it "flags a type nothing it loads declares" do
      assert_equal(
        ["/shipped/shop.rbs:2:13...2:21: Could not find ::Secret"],
        shipped_errors("class Shop\n  def open: (::Secret secret) -> void\nend\n")
      )
    end

    it "flags a superclass nothing it loads declares" do
      assert_equal(
        ["/shipped/shop.rbs:1:0...2:3: Could not find super class: ::Secret"],
        shipped_errors("class Shop < ::Secret\nend\n")
      )
    end

    it "leaves out an error inside a signature it loads but does not ship" do
      assert_empty(shipped_errors("class Shop\nend\n", "class Library\n  def log: () -> ::Missing\nend\n"))
    end
  end
end
