import Foundation
import Shared

/// The whole configuration of Caddy. `services` are the added ones; known services without a key answer "no key".
func caddyfile(services: [Service], dir: String = Place.dir, address: String = Place.address) -> String {
    let all = services + catalog.filter { known in !services.contains { $0.id == known.id } }
    let list = all.map { "\"\($0.id)\":\($0.isReady)" }.joined(separator: ",")
    let port = address.split(separator: ":")
    let text = """
    {
    	admin off
    	persist_config off
    	auto_https off
    	# One log for everything. "request" holds the headers, so all of it is dropped.
    	log {
    		output file \(dir)/\(Place.log) {
    			mode 0644
    			roll_size 5MiB
    			roll_keep 2
    			roll_uncompressed
    		}
    		format filter {
    			wrap json {
    				time_format iso8601
    			}
    			request delete
    			resp_headers delete
    		}
    	}
    }

    # Take back what Caddy adds by itself. Its "Via" in the answer is added late, so there it is
    # replaced by the service's own, or deleted when the service sent none.
    (unchanged) {
    	header_up -Via
    	header_up -X-Forwarded-For
    	header_up -X-Forwarded-Proto
    	header_up -X-Forwarded-Host
    	transport http {
    		compression off
    		response_header_timeout 15m
    	}
    	@via header Via *
    	handle_response @via {
    		header >Via {rp.header.Via}
    		copy_response
    	}
    	handle_response {
    		header -Via
    		copy_response
    	}
    }

    http://:\(port[1]) {
    	bind \(port[0])
    	log
    	log_append <path {path}    # "<": before the request is handled, so a broken stream has it too
    	log_append <method {method}

    	# Web pages are kept out: a browser sends Origin or Sec-Fetch-Site. TRACE would show the key.
    	@_outsider not {
    		method GET HEAD POST PUT PATCH DELETE
    		header Host \(address)
    		header !Origin
    		header !Sec-Fetch-Site
    	}
    	route {
    	handle @_outsider {
    \(reply(403, "caller_not_allowed", "only programs on this Mac may use it, not web pages.",
            "Send GET, HEAD, POST, PUT, PATCH or DELETE to http://\(address) without the headers Origin and Sec-Fetch-Site."))
    	}
    	@_list vars {path} /
    	handle @_list {
    		respond `{"from":"key-proxy","revision":"REVISION","services":{\(list)}}` 200
    	}
    \(all.map { block($0, dir: dir) }.joined(separator: "\n"))
    	handle {
    \(reply(404, "unknown_service", "there is no such service here.",
            "The address is http://\(address)/<service>/<path>. GET http://\(address)/ lists the services."))
    	}
    	}
    	handle_errors 504 {
    		log_append cause {err.message}
    \(reply(504, "timeout", "the service did not answer in time. It may still have done the work.", "Try again later."))
    	}
    	handle_errors {
    		log_append cause {err.message}
    		@_local expression `{vars.local} != null`
    		handle @_local {
    \(reply(502, "local_not_running", "the program with the local model does not answer at {vars.local}.",
            "Ask the owner of this Mac to start it and its server."))
    		}
    \(reply(502, "unreachable", "the service could not be reached, or it broke off before answering.",
            "Check the internet connection and try again. The cause is in \(dir)/\(Place.log)"))
    	}
    }

    """
    let marker = #""revision":"REVISION""#    // with its quotes, which no name, address or path may contain
    return text.replacingOccurrences(of: marker, with: #""revision":""# + revision(of: text) + "\"")
}

/// The running Caddy names its revision at "/", so the helper sees when a new configuration is in force.
func revision(of text: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return String(hash, radix: 16)
}

/// An answer of key-proxy itself: status, type, why, what to do. The type is in the log too.
private func reply(_ status: Int, _ type: String, _ message: String, _ whatToDo: String) -> String {
    """
    		log_append refused \(type)
    		respond `{"error":{"from":"key-proxy","type":"\(type)","message":"key-proxy: \(message)","what_to_do":"\(whatToDo)"}}` \(status)
    """
}

/// One service: its allowed paths go to its own address with its own key, the rest is refused.
private func block(_ s: Service, dir: String) -> String {
    let claude = s.id == "anthropic"    // also answers at the addresses from before there were several services
    var match = "path /\(s.id)/*"
    if !s.paths.isEmpty {    // vars compares the whole path exactly; "path" ignores case
        match = "vars {path} " + s.paths.map { "/\(s.id)\($0)" }.joined(separator: " ")
        if claude { match += " " + s.paths.joined(separator: " ") }
    }
    var text = "\t@\(s.id) \(match)\n\thandle @\(s.id) {\n\t\tlog_append <service \(s.id)\n"
    if !s.isReady {
        text += reply(401, "no_key", s.isLocal ? "\(s.id) has not been added." : "no key is set for \(s.id).", "The owner of this Mac adds it in the Key Proxy app.")
    } else {
        let header = s.header.components(separatedBy: ": ")
        let before = header.count > 1 ? header[1] + " " : ""
        let key = s.last4 == nil ? "-\(header[0])" : "\(header[0]) \"\(before){file.\(dir)/private/\(s.id).key}\""
        // A program may send a made-up key of its own in the other header; the service must not take that one.
        let other = s.sort == .model || s.isLocal ? (header[0].lowercased() == "authorization" ? "X-Api-Key" : "Authorization") : nil
        text += """
        \(s.isLocal ? "\t\tvars local \(s.host)\n" : "")\
        		vars until {file.\(dir)/\(Place.on)/\(s.id)}
        		@\(s.id)_on expression `{vars.until}.matches('^[0-9]{1,12}$') && int({vars.until}) > int({time.now.unix})`
        		handle @\(s.id)_on {
        			uri strip_prefix /\(s.id)
        			reverse_proxy \(s.scheme)\(s.host) {
        				header_up Host \(s.host)
        \(other.map { "\t\t\t\theader_up -\($0)\n" } ?? "")\
        				header_up \(key)
        				import unchanged
        			}
        		}
        		handle {
        \(reply(403, "switched_off", "\(s.id) is switched off.",
                "Ask the owner of this Mac to switch it on in the Key Proxy app."))
        		}
        """
    }
    text += "\n\t}\n"
    if s.paths.isEmpty { return text }
    return text + """
    	@\(s.id)_rest path /\(s.id) /\(s.id)/*\(claude ? " /v1/*" : "")
    	handle @\(s.id)_rest {
    		log_append <service \(s.id)
    \(reply(403, "path_not_allowed", "this path of \(s.id) is not allowed.", "Use one of: \(s.paths.joined(separator: ", "))."))
    	}

    """
}
