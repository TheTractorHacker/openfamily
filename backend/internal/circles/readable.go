package circles

// ServerReadableIDsSQL is a SQL uuid[] of the live circles through which the
// server may read the plaintext of the user in the SQL expression user: a query
// parameter ("$1") or a column of an outer query ("u.id").
//
// e2ee_member_server_ok depends only on (circle, user) but takes milliseconds,
// so a query over locations must not call it for each row. Here it runs once
// per circle of the user. With a parameter the array is an uncorrelated
// sub-select, which PostgreSQL evaluates at most once per query. With a column,
// put it in a LATERAL sub-select with OFFSET 0, so that it is evaluated once per
// outer row, and never inside the part that reads locations.
//
// Nothing is lost by looking at live memberships only: both branches of
// e2ee_member_server_ok require one.
func ServerReadableIDsSQL(user string) string {
	return "ARRAY(SELECT rm.circle_id FROM live_circle_members rm WHERE rm.user_id = " + user +
		" AND e2ee_member_server_ok(rm.circle_id, " + user + "))"
}

// ServerReadableRowSQL is a predicate that is true when the server may read a
// row whose private circle is in column circleCol (NULL: not from a private
// circle). ids is a uuid[] expression, normally ServerReadableIDsSQL.
func ServerReadableRowSQL(circleCol, ids string) string {
	return "(" + circleCol + " IS NULL OR " + circleCol + " = ANY (" + ids + "))"
}
