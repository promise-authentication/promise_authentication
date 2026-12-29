# EmailInquire accepts local parts that SMTP refuses: a dot at the start or
# end, or two in a row (john.@gmail.com, jo..hn@gmail.com). Scaleway answers
# 501 and no mail can ever arrive, so such an address gets the dots fixed as
# a hint, and it can't be submitted as it is.
module EmailSyntax
  # The address with its local part's dots fixed, or nil if they're fine.
  def self.dots_fixed(email)
    local, at, domain = email.to_s.rpartition('@')
    return if at.empty?

    fixed = local.squeeze('.').delete_prefix('.').delete_suffix('.')
    "#{fixed}@#{domain}" unless fixed == local || fixed.empty?
  end
end
