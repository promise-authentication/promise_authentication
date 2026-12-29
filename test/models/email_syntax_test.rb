require 'test_helper'

class EmailSyntaxTest < ActiveSupport::TestCase
  test 'fixes the dots SMTP refuses in the local part' do
    assert_equal 'john.doe@gmail.com', EmailSyntax.dots_fixed('john.doe.@gmail.com')
    assert_equal 'john.doe@gmail.com', EmailSyntax.dots_fixed('john..doe@gmail.com')
    assert_equal 'john@gmail.com', EmailSyntax.dots_fixed('.john@gmail.com')
  end

  test 'leaves good addresses and hopeless ones alone' do
    assert_nil EmailSyntax.dots_fixed('john.doe@gmail.com')
    assert_nil EmailSyntax.dots_fixed('john.doe@mail.gmail.com')
    assert_nil EmailSyntax.dots_fixed('.@gmail.com')
    assert_nil EmailSyntax.dots_fixed('no-at-sign')
    assert_nil EmailSyntax.dots_fixed(nil)
  end
end
